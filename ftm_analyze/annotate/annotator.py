"""
Annotate entity mentions as per-word ZWJ markers in indexText.

See ``annotations.md`` for the full spec and rationale. Short version:

    Jane‍__PER__‍__doejane__ Doe‍__PER__‍__doejane__

Each surface word of an annotated span carries the annotation markers, joined
by ZWJ (U+200D) characters. ``openaleph-search`` tokenizes this back into
same-position terms via a ``pattern_capture`` filter so proximity queries like
``"crime __PER__"~5`` work while phrase queries on surface text are unaffected.
"""

import re
from typing import Iterable, Self

import regex
from followthemoney import E, EntityProxy, Property, Schema, model, registry
from normality import collapse_spaces, slugify
from pydantic import BaseModel
from rigour.names import normalize_name, pick_name
from rigour.text.normalize import Normalize
from shingles.match import PhraseMatcher, phrase_patterns
from shingles.normalize import Normalizer
from shingles.tokenize import Profile, tokenize

from ftm_analyze.analysis.util import (
    TAG_COMPANY,
    TAG_EMAIL,
    TAG_IBAN,
    TAG_LOCATION,
    TAG_NAME,
    TAG_PERSON,
    TAG_PHONE,
)
from ftm_analyze.annotate.symbols import get_symbol_annotations

ZWJ = "‍"
MENTION_TYPES = {
    TAG_NAME.name: "LEG",
    TAG_PERSON.name: "PER",
    TAG_COMPANY.name: "ORG",
    TAG_EMAIL.name: "EMAIL",
    TAG_PHONE.name: "PHONE",
    TAG_IBAN.name: "IBAN",
    TAG_LOCATION.name: "LOC",
}
PER = "Person"
ORG = "Organization"
LEG = "LegalEntity"
NAMED = {TAG_COMPANY.name, TAG_PERSON.name, TAG_NAME.name}
HTML_TAG_RE = r"<[^>]*>"
SPACE_RE = re.compile(r"\s")
# start of a marker in annotated text; a bare ZWJ also occurs in plain text
MARKER = ZWJ + "__"

# Surface forms are matched as written (case kept, NFC only), on whole words.
# Words split at apostrophes and hyphens, so "Doe" also matches in "Doe's" and
# "Doe-led"; `_` is a word character, so the `__CODE__` markers of annotated
# text stay words of their own and never match a value. Scripts written
# without spaces between words have one token per character (with its marks),
# so a name matches inside a run of text ("习近平" in "国家主席习近平今天").
UNSEGMENTED = r"\p{Han}\p{Hiragana}\p{Katakana}\p{Thai}\p{Lao}\p{Khmer}\p{Myanmar}"
SURFACE = Profile(
    name="annotate",
    pattern=regex.compile(
        rf"(?V1)[{UNSEGMENTED}]\p{{M}}*"
        rf"|[[\p{{L}}\p{{N}}_]--[{UNSEGMENTED}]]"
        rf"[[\p{{L}}\p{{N}}_\p{{M}}]--[{UNSEGMENTED}]]*"
    ),
    normalizer=Normalizer(Normalize.NFC),
)


def clean_text(text: str) -> str:
    """Strip HTML tags and collapse whitespace."""
    text = re.sub(HTML_TAG_RE, " ", text)
    return collapse_spaces(text) or ""


def _entity_id(value: str) -> str | None:
    normalized = normalize_name(value)
    if not normalized:
        return None
    slug = slugify(normalized, sep="")
    return slug or None


class Annotation(BaseModel):
    """A single annotated surface form and its markers.

    Emits ZWJ-joined per-word markers on ``annotate``:

        Jane‍__PER__‍__doejane__ Doe‍__PER__‍__doejane__
    """

    value: str
    canonical: str | None = None
    names: set[str] = set()
    props: set[str] = set()

    @property
    def is_name(self) -> bool:
        return bool(NAMED & self.props)

    @property
    def symbols(self) -> set[str]:
        if self._schema:
            return get_symbol_annotations(self._schema, *self._names)
        return set()

    @property
    def _names(self) -> set[str]:
        if self.is_name:
            return set([self.value, *self.names])
        return set()

    @property
    def _type_codes(self) -> set[str]:
        codes = {MENTION_TYPES[p] for p in self.props if p in MENTION_TYPES}
        if self.is_name:
            codes.add(MENTION_TYPES[TAG_NAME.name])
        return codes

    @property
    def entity_id(self) -> str | None:
        if not self.is_name:
            return None
        return _entity_id(self.canonical or self.value)

    @property
    def _schema(self) -> Schema | None:
        if self.is_name:
            if TAG_PERSON.name in self.props:
                return model[PER]
            if TAG_COMPANY.name in self.props:
                return model[ORG]
            return model[LEG]

    @property
    def tokens(self) -> list[str]:
        """Marker codes (unwrapped) in stable order for per-word decoration."""
        codes: list[str] = sorted(self._type_codes)
        eid = self.entity_id
        if eid:
            codes.append(eid)
        codes.extend(sorted(self.symbols))
        return codes

    @property
    def suffix(self) -> str:
        codes = self.tokens
        if not codes:
            return ""
        return ZWJ + ZWJ.join(f"__{c}__" for c in codes)

    def annotate(self, text: str) -> str:
        return Decorator([self])(text)

    def update(self, a: Self) -> None:
        if self.value != a.value:
            raise ValueError(f"Invalid value from update annotation: `{a.value}`")
        self.names.update(a.names)
        self.props.update(a.props)
        if self.canonical is None and a.canonical is not None:
            self.canonical = a.canonical

    @classmethod
    def from_entity(cls, value: str, e: EntityProxy) -> Self:
        if not e.schema.is_a("LegalEntity"):
            raise ValueError(f"Invalid schema: `{e.schema}` (not a LegalEntity)")
        props = {TAG_NAME.name}
        if e.schema.is_a(ORG):
            props.add(TAG_COMPANY.name)
        if e.schema.is_a(PER):
            props.add(TAG_PERSON.name)
        names = set(e.get_type_values(registry.name, matchable=True))
        canonical = e.caption or pick_name(list(names)) or value
        return cls(
            value=value,
            canonical=canonical,
            names=names,
            props=props,
        )


class Decorator:
    """Annotations compiled into one `PhraseMatcher`, applied in one pass.

    Matches are leftmost-longest on whole words: "Jane Doe" is decorated as a
    whole, "Jane" only where it stands alone, and never inside "Janet". The
    text between the words of a value has to match too, minus whitespace.
    """

    def __init__(self, annotations: Iterable[Annotation]) -> None:
        # one rule per pattern; values that only differ in whitespace or in
        # the punctuation around them share a pattern, the first by value wins
        rules: dict[str, tuple[str, str]] = {}
        for a in sorted(annotations, key=lambda a: a.value):
            tokens = tokenize(a.value, SURFACE)
            # the words and what is written between them, minus whitespace:
            # "Jane Doe" doesn't match "Jane. Doe", nor an email a hostname
            pattern = "".join(phrase_patterns([a.value], SURFACE, gaps=True))
            if pattern and pattern not in rules:
                suffix = a.suffix
                if suffix:
                    tail = SPACE_RE.split(a.value[tokens[-1].end :], maxsplit=1)[0]
                    rules[pattern] = (suffix, tail)
        self.rules = list(rules.values())
        self.matcher = PhraseMatcher(rules, gaps=True) if rules else None

    def __call__(self, text: str) -> str:
        if self.matcher is None:
            return text
        tokens = tokenize(text, SURFACE)
        parts: list[str] = []
        pos = 0
        for m in self.matcher.find(tokens, text):
            suffix, tail = self.rules[m.pattern]
            end = m.end
            # punctuation the value ends with ("Inc.") goes before the suffix
            # where the text has it too, unless a word follows ("Hooligan-"
            # in "Hooligan-Gruppen"): a suffix never touches the next word
            if (
                tail
                and text.startswith(tail, end)
                and SURFACE.pattern.match(text, end + len(tail)) is None
            ):
                end += len(tail)
            # Skip surface words that are already followed by a ZWJ marker so
            # repeated passes stay idempotent. The marker sits before the next
            # space, not always right after the match ("Jean" in a decorated
            # "Jean-Pierre").
            space = SPACE_RE.search(text, end)
            if MARKER in text[end : space.start() if space else len(text)]:
                continue
            # each surface word of the span carries the suffix, after its
            # trailing punctuation ("Mrs.") but before the following space
            for i in range(m.first, m.last):
                space = SPACE_RE.search(text, tokens[i].end, tokens[i + 1].start)
                if space is not None:
                    parts.extend((text[pos : space.start()], suffix))
                    pos = space.start()
            parts.extend((text[pos:end], suffix))
            pos = end
        parts.append(text[pos:])
        return "".join(parts)


class Annotator:
    def __init__(self, entity: EntityProxy) -> None:
        self.entity = entity
        self.annotations: dict[str, Annotation] = {}
        self._decorator: Decorator | None = None

    def add(self, a: Annotation) -> None:
        if not a.props & set(MENTION_TYPES):
            # skip non mentions
            return
        if a.value in self.annotations:
            self.annotations[a.value].update(a)
        else:
            self.annotations[a.value] = a
        self._decorator = None

    def add_tag(self, prop: Property | str, value: str) -> None:
        if isinstance(prop, Property):
            prop = prop.name
        a = Annotation(props={prop}, value=value)
        self.add(a)

    def add_mention(self, value: str, e: EntityProxy) -> None:
        a = Annotation.from_entity(value, e)
        self.add(a)

    def annotate_text(self, text: str) -> str:
        # All surface forms in one pass: leftmost-longest matching decorates
        # "Jane Doe" as a whole and "Jane" only where it stands alone, so no
        # sorting is needed; the ZWJ check in Decorator leaves already-tagged
        # words untouched on subsequent passes.
        if self._decorator is None:
            self._decorator = Decorator(self.annotations.values())
        return self._decorator(text)

    def patch_entity(self, target: EntityProxy) -> None:
        """Replace each text-typed property on ``target`` with the annotated
        version of its values read from ``self.entity``. Writes per-property
        so bodyText stays bodyText, summary stays summary, etc."""
        for prop in self.entity.iterprops():
            if prop.type != registry.text:
                continue
            annotated: list[str] = []
            for value in self.entity.get(prop):
                cleaned = clean_text(value)
                patched = self.annotate_text(cleaned)
                if patched:
                    annotated.append(patched)
            if annotated:
                target.set(prop, annotated, cleaned=True, quiet=True)


def annotate_entity(e: E) -> E:
    if not e.schema.is_a("Analyzable"):
        return e
    annotator = Annotator(e)
    schema = model["Analyzable"]
    for prop in schema.properties:
        for value in e.get(prop):
            annotator.add_tag(prop, value)
    annotator.patch_entity(e)
    return e
