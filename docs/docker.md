# Docker

`ftm-analyze` provides multi-stage Docker builds with separate images for each NER backend. This allows you to choose the right trade-off between image size and functionality.

## Available Images

All images are published to GitHub Container Registry:

```
ghcr.io/openaleph/ftm-analyze:<tag>
```

### Image Variants

| Variant | Tag | Description | Size (est.) |
|---------|-----|-------------|-------------|
| **spacy** | `latest`, `spacy` | Full spaCy with 15 language models | ~1.35GB |
| **spacy-slim** | `spacy-slim` | spaCy with EN, DE, FR, ES models only | ~1.1GB |
| **flair** | `flair` | Flair NER (downloads models at runtime) | ~1.75GB |
| **gliner** | `gliner` | GLiNER zero-shot NER | ~1.1GB |
| **transformers** | `transformers` | HuggingFace transformers (BERT) | ~1.2GB |
| **minimal** | `minimal` | No NER backend (for testing/custom setups) | ~1GB |
| **flair-gpu** | `flair-gpu` | Flair NER with CUDA torch (nvidia runtime required) | ~7GB |
| **gliner-gpu** | `gliner-gpu` | GLiNER zero-shot NER with CUDA torch (nvidia runtime required) | ~6.5GB |
| **transformers-gpu** | `transformers-gpu` | HuggingFace transformers (BERT) with CUDA torch (nvidia runtime required) | ~6.5GB |

All images ship the fastText type model (about 460 MB, included in the sizes above) that filters noise from the NER results, see [`ner_type_model_confidence`](./reference/settings.md#ner_type_model_confidence).

### Pulling Images

```bash
# Default (spacy with all language models)
docker pull ghcr.io/openaleph/ftm-analyze:latest

# Specific variant
docker pull ghcr.io/openaleph/ftm-analyze:spacy-slim

# Specific version
docker pull ghcr.io/openaleph/ftm-analyze:1.2.3-spacy-slim
```

## Building Locally

### Prerequisites

Docker with BuildKit support (Docker 23+ has it enabled by default):

```bash
export DOCKER_BUILDKIT=1
```

### Build Commands

```bash
# Build specific variant
docker build --target spacy -t ftm-analyze:spacy .
docker build --target spacy-slim -t ftm-analyze:spacy-slim .
docker build --target flair -t ftm-analyze:flair .
docker build --target gliner -t ftm-analyze:gliner .
docker build --target transformers -t ftm-analyze:transformers .
docker build --target minimal -t ftm-analyze:minimal .

# GPU (nvidia/cuda) flavors of the torch-based backends
docker build --target flair-gpu -t ftm-analyze:flair-gpu .
docker build --target gliner-gpu -t ftm-analyze:gliner-gpu .
docker build --target transformers-gpu -t ftm-analyze:transformers-gpu .

# Or use make targets
make build-docker-spacy
make build-docker-spacy-slim
make build-docker          # builds all variants
```

### Build Arguments

| Argument | Default | Description |
|----------|---------|-------------|
| `PYTHON_VERSION` | `3.14` | Python version for base image |

```bash
docker build --target spacy --build-arg PYTHON_VERSION=3.12 -t ftm-analyze:py312 .
```

## Choosing a Variant

### spacy (default)

Best for production deployments requiring multi-language support.

**Included language models:**

- Western European: English, German, French, Spanish, Portuguese, Italian, Dutch
- Eastern European: Russian, Polish, Romanian, Macedonian
- Nordic: Norwegian, Danish
- Other: Greek, Lithuanian

```bash
docker run ghcr.io/openaleph/ftm-analyze:spacy ftm-analyze --help
```

### spacy-slim

Recommended for deployments focused on Western European languages. ~250MB smaller than full spacy.

**Included language models:** English, German, French, Spanish

```bash
docker run ghcr.io/openaleph/ftm-analyze:spacy-slim ftm-analyze --help
```

### flair

Uses [Flair](https://github.com/flairNLP/flair) for NER. Models are downloaded at runtime on first use.

!!! warning
    Flair downloads models (~500MB+) on first run. Consider mounting a volume for `/root/.flair` to persist models.

```bash
docker run -v flair-cache:/root/.flair ghcr.io/openaleph/ftm-analyze:flair ftm-analyze --help
```

### gliner

Uses [GLiNER](https://github.com/urchade/GLiNER) for zero-shot NER. Good for custom entity types.

```bash
docker run ghcr.io/openaleph/ftm-analyze:gliner ftm-analyze --help
```

### transformers

Uses HuggingFace transformers with BERT-based models. Models downloaded at runtime.

```bash
docker run -v hf-cache:/root/.cache/huggingface ghcr.io/openaleph/ftm-analyze:transformers ftm-analyze --help
```

### minimal

No NER backend included. Useful for:

- Testing and development
- Custom NER configurations
- Running only pattern extraction (emails, phones, IBANs)

```bash
docker run ghcr.io/openaleph/ftm-analyze:minimal ftm-analyze --help
```

### GPU variants (flair-gpu, gliner-gpu, transformers-gpu)

The default images are strictly CPU-only: they install the `+cpu` torch build from the [PyTorch package index](https://download.pytorch.org/whl/cpu), which keeps them free of the multi-GB `nvidia-*` CUDA packages. The `-gpu` flavors install the regular PyPI torch build instead, which bundles its own CUDA runtime, so no CUDA base image is needed.

Running them requires an nvidia GPU on the host with the nvidia driver and the [nvidia-container-toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/) installed:

```bash
docker run --gpus all -v flair-cache:/root/.flair ghcr.io/openaleph/ftm-analyze:flair-gpu ftm-analyze --help
```

Without `--gpus all` (or on a host without a GPU) the images still work, torch just falls back to CPU execution. To pin the device (e.g. a second GPU), set [`FTM_ANALYZE_DEVICE`](./reference/settings.md#device), for example `-e FTM_ANALYZE_DEVICE=cuda:1`.

## Running with Docker

### Basic Usage

```bash
# Analyze entities from a file
docker run -v $(pwd)/data:/data ghcr.io/openaleph/ftm-analyze:spacy \
    ftm-analyze analyze -i /data/entities.ftm.json -o /data/output.ftm.json

# Analyze text directly
echo "Angela Merkel met with Emmanuel Macron in Berlin." | \
    docker run -i ghcr.io/openaleph/ftm-analyze:spacy-slim \
    ftm-analyze analyze-text
```

### With OpenAleph Queue

```bash
docker run \
    -e DATABASE_URL=postgresql://user:pass@host/db \
    -e PROCRASTINATE_APP=ftm_analyze.tasks.app \
    ghcr.io/openaleph/ftm-analyze:spacy \
    procrastinate worker -q analyze
```

### Environment Variables

Configure the NER engine and other settings via environment variables:

```bash
docker run \
    -e FTM_ANALYZE_NER_ENGINE=spacy \
    -e FTM_ANALYZE_RESOLVE_MENTIONS=true \
    -e FTM_ANALYZE_ANNOTATE=true \
    ghcr.io/openaleph/ftm-analyze:spacy \
    ftm-analyze analyze -i /data/input.json
```

See [Settings Reference](./reference/settings.md) for all available options.

## Model Volume Mounts

For production deployments, you can mount external volumes for model storage instead of baking models into the image. This enables:

- Sharing models across containers
- Updating models without rebuilding images
- Running large models without baking them into every image
- Persisting downloaded models across container restarts

### Volume Configuration by Engine

#### spaCy

`spacy.load()` accepts a model directory as well as a package name, so `FTM_ANALYZE_SPACY_MODELS_<LANG>` can point at a model on a mounted volume. This is how to run the large (`lg`) models without baking them into the image. Unpack the model wheels once into a shared directory with `contrib/download-spacy-models.sh` (a wheel is a zip, no pip needed):

```bash
contrib/download-spacy-models.sh /srv/models/spacy en_core_web_lg de_core_news_lg
```

The model version must match the spaCy minor version of the image (`3.8.0` for spaCy 3.8, override with `SPACY_MODELS_VERSION`). The script prints the directory to configure for each model: the versioned subdirectory containing `config.cfg`, not the package root.

Mount it read-only and override the languages that should use it:

```bash
docker run \
    -v /srv/models/spacy:/models/spacy:ro \
    -e FTM_ANALYZE_SPACY_MODELS_ENG=/models/spacy/en_core_web_lg/en_core_web_lg-3.8.0 \
    -e FTM_ANALYZE_SPACY_MODELS_DEU=/models/spacy/de_core_news_lg/de_core_news_lg-3.8.0 \
    ghcr.io/openaleph/ftm-analyze:spacy-slim \
    ftm-analyze analyze -i /data/input.json
```

Use the `spacy` or `spacy-slim` image, they keep the small models as fallbacks for every language that is not overridden. The `minimal` image has NER disabled and no spaCy models, so every detected language would need an override. Russian models need `pymorphy3`, which only the `spacy` image ships.

Models are loaded lazily on the first document in a language, so a wrong path only fails once the queue reaches such a document. Check the paths at deploy time:

```bash
docker run --rm -v /srv/models/spacy:/models/spacy:ro \
    ghcr.io/openaleph/ftm-analyze:spacy-slim \
    python -c "import spacy; spacy.load('/models/spacy/en_core_web_lg/en_core_web_lg-3.8.0')"
```

!!! warning "Memory"
    A shared mount saves image size and disk, not RAM: every worker process loads its own copy. A process keeps every configured model it has used in memory (no eviction), and a `lg` model takes roughly 0.6 to 0.8 GB, mostly its word vectors. Override only the languages that need it and size the memory limit for the worst case. The `md` models (e.g. `en_core_web_md`) keep only about 20k vectors and are a much cheaper middle ground.

#### Flair

Flair downloads models to `~/.flair` by default. Mount a volume and set the cache directory:

```bash
docker run \
    -v flair-models:/models/flair \
    -e FLAIR_CACHE_ROOT=/models/flair \
    ghcr.io/openaleph/ftm-analyze:flair \
    ftm-analyze analyze -i /data/input.json
```

#### GLiNER / Transformers (HuggingFace)

Both GLiNER and transformers use the HuggingFace cache. Mount a volume and set `HF_HOME`:

```bash
docker run \
    -v huggingface-cache:/models/huggingface \
    -e HF_HOME=/models/huggingface \
    ghcr.io/openaleph/ftm-analyze:gliner \
    ftm-analyze analyze -i /data/input.json
```

### Pre-warming Model Cache

To pre-download models into a volume for offline use:

```bash
# Create volume
docker volume create ftm-models

# Download Flair models
docker run --rm \
    -v ftm-models:/models \
    -e FLAIR_CACHE_ROOT=/models/flair \
    ghcr.io/openaleph/ftm-analyze:flair \
    python -c "from flair.models import SequenceTagger; SequenceTagger.load('ner')"

# Download HuggingFace models (GLiNER)
docker run --rm \
    -v ftm-models:/models \
    -e HF_HOME=/models/huggingface \
    ghcr.io/openaleph/ftm-analyze:gliner \
    python -c "from gliner import GLiNER; GLiNER.from_pretrained('urchade/gliner_small-v2.1')"
```

### Environment Variable Reference

| Variable | Engine | Description |
|----------|--------|-------------|
| `FTM_ANALYZE_SPACY_MODELS_<LANG>` | spaCy | Override model (package name or model directory) for specific language |
| `FLAIR_CACHE_ROOT` | Flair | Flair model cache directory |
| `HF_HOME` | GLiNER, Transformers | HuggingFace cache directory |
| `TRANSFORMERS_CACHE` | Transformers | Alternative to HF_HOME |
| `FTM_ANALYZE_GLINER_MODEL` | GLiNER | Model name/path |
| `FTM_ANALYZE_BERT_MODEL` | Transformers | Model name/path |

## Build Architecture

The Dockerfile uses multi-stage builds for optimal caching and minimal image size:

```mermaid
flowchart TB
    subgraph parallel["Parallel Stages"]
        direction TB
        builder["builder\n(build tools + pyicu wheel)"]
        models-ftm["models-ftm\n(FTM prediction model)"]
        spacy-models["spacy-models\n(15 language models)"]
        spacy-models-slim["spacy-models-slim\n(4 language models)"]
    end

    python-base["python-base\n(python:3.14-slim + libicu)"]

    python-base --> builder
    python-base --> models-ftm
    python-base --> spacy-models
    python-base --> spacy-models-slim

    builder --> deps-builder["deps-builder\n(install + clean deps)"]
    deps-builder --> deps-base["deps-base\n(clean runtime)"]

    deps-base --> app-base["app-base\n(application code)"]
    models-ftm -.-> app-base

    subgraph variants["Final Variants"]
        direction LR
        spacy["spacy\n(default)"]
        spacy-slim["spacy-slim"]
        flair["flair"]
        gliner["gliner"]
        transformers["transformers"]
        minimal["minimal"]
    end

    app-base --> variants
    spacy-models -.-> spacy
    spacy-models-slim -.-> spacy-slim

    style python-base fill:#e1f5fe
    style app-base fill:#fff3e0
    style variants fill:#e8f5e9
    style parallel fill:#fce4ec
```

### Size Optimizations

The build applies several optimizations to reduce image size:

- **No build tools in runtime** - Compilation happens in builder stage
- **Stripped binaries** - Debug symbols removed from `.so` files
- **No bytecode** - `.pyc` files excluded via `--no-compile`
- **Cleaned site-packages** - Tests, docs, and metadata removed
- **No pip/setuptools** - Removed from final image (not needed at runtime)
