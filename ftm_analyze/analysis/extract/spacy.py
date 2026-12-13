from functools import lru_cache

from followthemoney.types import registry
from ftmq.util import EntityProxy
from rigour.langs import list_to_alpha3

from ftm_analyze.analysis.extract.base import NERs, ner_result
from ftm_analyze.settings import Settings

settings = Settings()
SPACY_MODELS = settings.spacy_models.model_dump()
# Only the entities are used. In the CNN pipelines (sm / md / lg) the NER has
# its own tok2vec, so everything else can go: about 2.5x faster.
UNUSED_PIPES = [
    "tagger",
    "morphologizer",
    "parser",
    "senter",
    "attribute_ruler",
    "lemmatizer",
    "trainable_lemmatizer",
]


# Cache every distinct configured model, so multilingual corpora never evict
# and reload models (reloading ru_core_news_sm re-reads the pymorphy3
# dictionaries every time).
@lru_cache(maxsize=len(set(SPACY_MODELS.values())))
def _load_model(model):
    """Load the spaCy model for the specified language"""
    import spacy

    nlp = spacy.load(model, exclude=UNUSED_PIPES)
    # a shared tok2vec nothing listens to anymore
    if "tok2vec" in nlp.pipe_names:
        if not nlp.get_pipe("tok2vec").listening_components:
            nlp.remove_pipe("tok2vec")
    return nlp


def _get_models(entity: EntityProxy):
    """Iterate over the NER models applicable to the given entity."""
    languages = entity.get_type_values(registry.language)
    models = set()
    for lang in list_to_alpha3(languages):
        model = SPACY_MODELS.get(lang)
        if model is not None:
            models.add(model)
    if not models:  # default
        models.add(SPACY_MODELS[settings.ner_default_lang])
    for model in models:
        yield _load_model(model)


def handle(entity: EntityProxy, text: str) -> NERs:
    """Extract named entities using spaCy."""
    for model in _get_models(entity):
        doc = model(text)
        for ent in doc.ents:
            yield from ner_result(
                ent.label_, ent.text, "Spacy", ent.start_char, ent.end_char
            )
