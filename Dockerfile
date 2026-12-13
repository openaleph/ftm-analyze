# syntax=docker/dockerfile:1.4
#
# Multi-stage Dockerfile for ftm-analyze with NER variant targets
#
# Build targets:
#   docker build --target spacy -t ftm-analyze:spacy .
#   docker build --target spacy-slim -t ftm-analyze:spacy-slim .
#   docker build --target flair -t ftm-analyze:flair .
#   docker build --target gliner -t ftm-analyze:gliner .
#   docker build --target transformers -t ftm-analyze:transformers .
#   docker build --target minimal -t ftm-analyze:minimal .
#
# GPU (nvidia/cuda) flavors of the torch-based backends. The default targets above
# are CPU-only; these install the CUDA torch build instead (several GB larger) and
# need the host nvidia driver + nvidia-container-toolkit at runtime (--gpus all):
#   docker build --target flair-gpu -t ftm-analyze:flair-gpu .
#   docker build --target gliner-gpu -t ftm-analyze:gliner-gpu .
#   docker build --target transformers-gpu -t ftm-analyze:transformers-gpu .
#
# Default target is 'spacy'

ARG PYTHON_VERSION=3.14

# =============================================================================
# Stage: python-base
# Runtime base with only necessary system libraries (no build tools)
# =============================================================================
FROM python:${PYTHON_VERSION}-slim AS python-base

# PIP_NO_CACHE_DIR is deliberately NOT set: every pip install below uses a BuildKit
# `--mount=type=cache,target=/root/.cache/pip` mount, which keeps the cache out of the
# image layers while making downloads reusable across rebuilds. Setting PIP_NO_CACHE_DIR=1
# would disable those mounts (pip treats any value, even 0, as "disable"), so leave it unset.
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

# Runtime dependencies only - libicu for pyicu
# Note: git NOT included - only needed at build time
# Use wildcard for libicu version (72 on bookworm, 76 on trixie)
RUN apt-get update -qq \
    && apt-get install -qq -y --no-install-recommends \
        'libicu[0-9][0-9]' \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# =============================================================================
# Stage: builder
# Build stage with compilation tools - produces wheels for native packages
# =============================================================================
FROM python-base AS builder

RUN apt-get update -qq \
    && apt-get install -qq -y --no-install-recommends \
        build-essential \
        pkg-config \
        libicu-dev \
        git \
        binutils \
    && rm -rf /var/lib/apt/lists/*

# The interpreter in python:slim was compiled without a C++ compiler, so its baked-in
# sysconfig records CXX=gcc. setuptools links C++ extensions with that driver, which
# silently drops the implicit -lstdc++ and produces .so files with unresolved C++ ABI
# symbols at import time (e.g. fasttext_pybind: undefined symbol
# _ZTVN10__cxxabiv120__function_type_infoE). Point the C++ toolchain at g++ so sdist
# builds (fasttext-numpy2, plyvel, pyicu have no cp314 wheels) link correctly.
ENV CXX=g++ \
    LDCXXSHARED="g++ -shared"

# Build pyicu wheel (requires compilation)
RUN --mount=type=cache,target=/root/.cache/pip \
    pip wheel --no-binary=:pyicu: --wheel-dir=/wheels pyicu

# =============================================================================
# Stage: models-ftm
# Download FTM type prediction model (parallel with other stages), used to
# filter noise from the NER results (`ner_type_model_confidence`)
# =============================================================================
FROM python-base AS models-ftm

RUN apt-get update -qq \
    && apt-get install -qq -y --no-install-recommends wget \
    && rm -rf /var/lib/apt/lists/*

RUN mkdir -p /app/models \
    && wget -q -O /app/models/model_type_prediction.ftz \
        https://cdn.investigativedata.org/ftm-analyze/model_type_prediction.ftz

# =============================================================================
# Stage: deps-base
# Install frozen dependencies from requirements.txt
# =============================================================================
FROM builder AS deps-builder

# Install pre-built pyicu wheel
RUN pip install /wheels/*.whl

RUN apt-get update -qq \
    && apt-get install -qq -y --no-install-recommends libleveldb-dev \
    && rm -rf /var/lib/apt/lists/*

# Install frozen dependencies with git available for VCS deps
#
# importlib-resources and colorama are installed on top of the export: when a package
# is reachable both through an extra and through a non-extra marker, `poetry export`
# drops the `extra == "..."` branch instead of widening the marker to "any", so the
# exported marker is too narrow for this image (python 3.14, linux):
#   adbc-driver-postgresql -> importlib-resources (unconditional) exported as python_version == "3.11"
#   openaleph-servicelayer -> colorama (unconditional)             exported as Windows only
# --no-deps means nothing backfills them, and the missing importlib_resources only
# surfaces at runtime, when ftm-lakehouse connects its postgres journal via adbc.
# Versions mirror poetry.lock. The `pip check` fails the build if the export loses
# another transitive dependency this way.
COPY requirements.txt requirements-openaleph.txt /app/
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install --no-deps --no-compile -r requirements-openaleph.txt \
    && pip install --no-compile "psycopg[binary]" "importlib-resources==7.1.0" "colorama==0.4.6" \
    && pip check

# Strip debug symbols from compiled extensions (~20-40MB savings)
RUN find /usr/local/lib/python*/site-packages -name "*.so" -exec strip --strip-unneeded {} + 2>/dev/null || true

# Remove unnecessary files from site-packages (~30-50MB savings)
# Be careful not to remove data files needed at runtime
RUN find /usr/local/lib/python*/site-packages -type d -name "tests" -exec rm -rf {} + 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -type d -name "test" -exec rm -rf {} + 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -type d -name "__pycache__" -exec rm -rf {} + 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -name "*.pyc" -delete 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -name "*.pyo" -delete 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -type d -name "docs" -exec rm -rf {} + 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -type d -name "doc" -exec rm -rf {} + 2>/dev/null || true

# Smoke test: import the C++ extensions built from sdist above (after strip/cleanup,
# so the final artifacts are validated). A mislinked extension only explodes at import
# time, this catches it at build time instead of in the running service.
RUN python -c "import fasttext, icu, plyvel"

# =============================================================================
# Stage: deps-base (clean runtime without build tools)
# =============================================================================
FROM python-base AS deps-base

# Copy cleaned site-packages from builder
COPY --from=deps-builder /usr/local/lib/python3.14/site-packages /usr/local/lib/python3.14/site-packages
COPY --from=deps-builder /usr/local/bin /usr/local/bin

# =============================================================================
# Stage: app-base
# Application code installation (no NER extras yet)
# =============================================================================
FROM deps-base AS app-base

# Copy application code
COPY pyproject.toml setup.py VERSION README.md /app/
COPY ftm_analyze /app/ftm_analyze
COPY models /app/models

# FTM type prediction model from the parallel stage, filters noise from the NER
# results (known names from the juditha automaton skip it)
COPY --from=models-ftm /app/models/model_type_prediction.ftz /app/models/model_type_prediction.ftz

# Copy .so files necessary for plyvel (juditha) - glob handles both x86_64 and aarch64
RUN --mount=from=deps-builder,target=/mnt \
    cp /mnt/usr/lib/*-linux-gnu/libleveldb.so.1d /usr/lib/*-linux-gnu/ \
    && cp /mnt/usr/lib/*-linux-gnu/libsnappy.so.1 /usr/lib/*-linux-gnu/

# Install app without deps (already installed from requirements-openaleph.txt)
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install --no-deps --no-compile .

# Final cleanup - remove pip/setuptools (not needed at runtime)
RUN pip uninstall -y pip setuptools 2>/dev/null || true \
    && rm -rf /root/.cache /tmp/* \
    && find /usr/local/lib/python*/site-packages -type d -name "__pycache__" -exec rm -rf {} + 2>/dev/null || true

ENV PROCRASTINATE_APP="ftm_analyze.tasks.app" \
    FTM_ANALYZE_NER_TYPE_MODEL_PATH=/app/models/model_type_prediction.ftz

# =============================================================================
# Stage: minimal
# Minimal image without any NER backend (for testing/development)
# =============================================================================
FROM app-base AS minimal

ENV FTM_ANALYZE_NER_ENGINE=""
ENTRYPOINT []

# =============================================================================
# Stage: spacy-models
# Download spaCy models (parallel stage for caching)
# =============================================================================
FROM python-base AS spacy-models

# spaCy's CLI imports click directly (spacy/cli/_util.py), but typer >=0.26 dropped
# click as a transitive dependency, so a bare `pip install spacy` no longer pulls it in
# and `python -m spacy download` fails with ModuleNotFoundError: No module named 'click'.
# Constrain spacy to the same major (3.x) as requirements.txt so downloaded model versions
# stay compatible with the spacy in the final image. 3.8.14 is excluded (as in
# pyproject.toml): that release ships no cp314 wheels, so it cannot install on python 3.14.
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install "spacy<4,!=3.8.14" "click<9"

# Download models - grouped by region for granular layer caching
# Western European (most common)
RUN python -m spacy download en_core_web_sm \
    && python -m spacy download de_core_news_sm \
    && python -m spacy download fr_core_news_sm \
    && python -m spacy download es_core_news_sm

# Southern/Western European
RUN python -m spacy download pt_core_news_sm \
    && python -m spacy download it_core_news_sm \
    && python -m spacy download nl_core_news_sm

# Eastern European
RUN python -m spacy download ru_core_news_sm \
    && python -m spacy download pl_core_news_sm \
    && python -m spacy download ro_core_news_sm \
    && python -m spacy download mk_core_news_sm

# Nordic + other
RUN python -m spacy download el_core_news_sm \
    && python -m spacy download lt_core_news_sm \
    && python -m spacy download nb_core_news_sm \
    && python -m spacy download da_core_news_sm

# =============================================================================
# Stage: spacy-models-slim
# Minimal set of spaCy models (EN, DE, FR, ES only) for smaller image
# =============================================================================
FROM python-base AS spacy-models-slim

# See spacy-models stage: typer >=0.26 dropped click, which spaCy's CLI still needs,
# and spacy 3.8.14 ships no cp314 wheels.
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install "spacy<4,!=3.8.14" "click<9"

RUN python -m spacy download en_core_web_sm \
    && python -m spacy download de_core_news_sm \
    && python -m spacy download fr_core_news_sm \
    && python -m spacy download es_core_news_sm

# =============================================================================
# Stage: spacy (DEFAULT)
# Full spaCy NER with all language models
# =============================================================================
FROM app-base AS spacy

# Copy spaCy model packages with dist-info from models stage
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/en_core_web_sm /usr/local/lib/python3.14/site-packages/en_core_web_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/de_core_news_sm /usr/local/lib/python3.14/site-packages/de_core_news_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/fr_core_news_sm /usr/local/lib/python3.14/site-packages/fr_core_news_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/es_core_news_sm /usr/local/lib/python3.14/site-packages/es_core_news_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/pt_core_news_sm /usr/local/lib/python3.14/site-packages/pt_core_news_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/it_core_news_sm /usr/local/lib/python3.14/site-packages/it_core_news_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/nl_core_news_sm /usr/local/lib/python3.14/site-packages/nl_core_news_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/ru_core_news_sm /usr/local/lib/python3.14/site-packages/ru_core_news_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/pl_core_news_sm /usr/local/lib/python3.14/site-packages/pl_core_news_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/ro_core_news_sm /usr/local/lib/python3.14/site-packages/ro_core_news_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/mk_core_news_sm /usr/local/lib/python3.14/site-packages/mk_core_news_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/el_core_news_sm /usr/local/lib/python3.14/site-packages/el_core_news_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/lt_core_news_sm /usr/local/lib/python3.14/site-packages/lt_core_news_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/nb_core_news_sm /usr/local/lib/python3.14/site-packages/nb_core_news_sm
COPY --from=spacy-models /usr/local/lib/python3.14/site-packages/da_core_news_sm /usr/local/lib/python3.14/site-packages/da_core_news_sm

# Copy dist-info directories and additional model dependencies (e.g., pymorphy3 for Russian)
RUN --mount=from=spacy-models,source=/usr/local/lib/python3.14/site-packages,target=/mnt \
    cp -r /mnt/*_core_*_sm*.dist-info /usr/local/lib/python3.14/site-packages/ \
    && cp -r /mnt/pymorphy3* /usr/local/lib/python3.14/site-packages/ 2>/dev/null || true \
    && cp -r /mnt/dawg* /usr/local/lib/python3.14/site-packages/ 2>/dev/null || true

ENV FTM_ANALYZE_NER_ENGINE=spacy
ENTRYPOINT []

# =============================================================================
# Stage: spacy-slim
# spaCy NER with only common language models (EN, DE, FR, ES)
# ~250MB smaller than full spacy
# =============================================================================
FROM app-base AS spacy-slim

# Copy spaCy model packages with dist-info from slim models stage
COPY --from=spacy-models-slim /usr/local/lib/python3.14/site-packages/en_core_web_sm /usr/local/lib/python3.14/site-packages/en_core_web_sm
COPY --from=spacy-models-slim /usr/local/lib/python3.14/site-packages/de_core_news_sm /usr/local/lib/python3.14/site-packages/de_core_news_sm
COPY --from=spacy-models-slim /usr/local/lib/python3.14/site-packages/fr_core_news_sm /usr/local/lib/python3.14/site-packages/fr_core_news_sm
COPY --from=spacy-models-slim /usr/local/lib/python3.14/site-packages/es_core_news_sm /usr/local/lib/python3.14/site-packages/es_core_news_sm
# Copy dist-info directories for package recognition
RUN --mount=from=spacy-models-slim,source=/usr/local/lib/python3.14/site-packages,target=/mnt \
    cp -r /mnt/*_core_*_sm*.dist-info /usr/local/lib/python3.14/site-packages/

ENV FTM_ANALYZE_NER_ENGINE=spacy
ENTRYPOINT []

# =============================================================================
# Stage: flair
# Flair NER backend (downloads models at runtime)
# =============================================================================
FROM app-base AS flair

# ensurepip only recreates pip3 / pip3.14 (not an unqualified `pip`) after app-base
# uninstalled pip, so invoke pip via `python -m pip`. Install the CPU-only torch build
# explicitly from the pytorch index first: otherwise flair pulls the default PyPI torch
# wheel, which on Linux is the CUDA build and drags in multi-GB nvidia-* packages.
RUN --mount=type=cache,target=/root/.cache/pip \
    python -m ensurepip 2>/dev/null || true \
    && python -m pip install --no-compile --index-url https://download.pytorch.org/whl/cpu torch \
    && python -m pip install --no-compile "flair>=0.15.1,<0.16.0" \
    && python -m pip uninstall -y pip setuptools 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -type d -name "__pycache__" -exec rm -rf {} + 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -name "*.pyc" -delete 2>/dev/null || true

ENV FTM_ANALYZE_NER_ENGINE=flair
ENTRYPOINT []

# =============================================================================
# Stage: gliner
# GLiNER zero-shot NER backend
# =============================================================================
FROM app-base AS gliner

# See the flair stage: `python -m pip` (ensurepip drops the unqualified `pip`) and an
# explicit CPU-only torch install first to avoid the CUDA wheel + nvidia-* packages.
RUN --mount=type=cache,target=/root/.cache/pip \
    python -m ensurepip 2>/dev/null || true \
    && python -m pip install --no-compile --index-url https://download.pytorch.org/whl/cpu torch \
    && python -m pip install --no-compile "gliner>=0.2,<1.0" \
    && python -m pip uninstall -y pip setuptools 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -type d -name "__pycache__" -exec rm -rf {} + 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -name "*.pyc" -delete 2>/dev/null || true

ENV FTM_ANALYZE_NER_ENGINE=gliner
ENTRYPOINT []

# =============================================================================
# Stage: transformers
# Hugging Face transformers NER backend (BERT, etc.)
# =============================================================================
FROM app-base AS transformers

# See the flair stage for the `python -m pip` + CPU-torch rationale. transformers does
# not depend on torch, but the BERT NER pipeline needs it at runtime, so torch is
# installed explicitly here (CPU build).
RUN --mount=type=cache,target=/root/.cache/pip \
    python -m ensurepip 2>/dev/null || true \
    && python -m pip install --no-compile --index-url https://download.pytorch.org/whl/cpu torch \
    && python -m pip install --no-compile "transformers>=4.57.1,<5.0.0" \
    && python -m pip uninstall -y pip setuptools 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -type d -name "__pycache__" -exec rm -rf {} + 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -name "*.pyc" -delete 2>/dev/null || true

ENV FTM_ANALYZE_NER_ENGINE=bert
ENTRYPOINT []

# =============================================================================
# Stage: flair-gpu
# Flair NER backend with CUDA torch (nvidia "gpu" flavor)
# =============================================================================
FROM app-base AS flair-gpu

# GPU flavor: install torch from the default PyPI index, which on linux is the CUDA
# build and pulls the bundled nvidia-* runtime wheels (several GB). No CUDA base image
# is needed since the wheels ship their own CUDA runtime; the host only needs the
# nvidia driver + nvidia-container-toolkit (docker run --gpus all). See the flair
# stage for the `python -m pip` (ensurepip) rationale.
RUN --mount=type=cache,target=/root/.cache/pip \
    python -m ensurepip 2>/dev/null || true \
    && python -m pip install --no-compile torch \
    && python -m pip install --no-compile "flair>=0.15.1,<0.16.0" \
    && python -m pip uninstall -y pip setuptools 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -type d -name "__pycache__" -exec rm -rf {} + 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -name "*.pyc" -delete 2>/dev/null || true

ENV FTM_ANALYZE_NER_ENGINE=flair
ENTRYPOINT []

# =============================================================================
# Stage: gliner-gpu
# GLiNER zero-shot NER backend with CUDA torch (nvidia "gpu" flavor)
# =============================================================================
FROM app-base AS gliner-gpu

# See the flair-gpu stage: default PyPI torch is the CUDA build on linux.
RUN --mount=type=cache,target=/root/.cache/pip \
    python -m ensurepip 2>/dev/null || true \
    && python -m pip install --no-compile torch \
    && python -m pip install --no-compile "gliner>=0.2,<1.0" \
    && python -m pip uninstall -y pip setuptools 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -type d -name "__pycache__" -exec rm -rf {} + 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -name "*.pyc" -delete 2>/dev/null || true

ENV FTM_ANALYZE_NER_ENGINE=gliner
ENTRYPOINT []

# =============================================================================
# Stage: transformers-gpu
# Hugging Face transformers NER backend with CUDA torch (nvidia "gpu" flavor)
# =============================================================================
FROM app-base AS transformers-gpu

# See the flair-gpu stage: default PyPI torch is the CUDA build on linux. transformers
# does not depend on torch, but the BERT NER pipeline needs it at runtime.
RUN --mount=type=cache,target=/root/.cache/pip \
    python -m ensurepip 2>/dev/null || true \
    && python -m pip install --no-compile torch \
    && python -m pip install --no-compile "transformers>=4.57.1,<5.0.0" \
    && python -m pip uninstall -y pip setuptools 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -type d -name "__pycache__" -exec rm -rf {} + 2>/dev/null || true \
    && find /usr/local/lib/python*/site-packages -name "*.pyc" -delete 2>/dev/null || true

ENV FTM_ANALYZE_NER_ENGINE=bert
ENTRYPOINT []
