# Flower Classifier (Oxford 102 Flowers)

![tests](https://github.com/nataliagalanalv/flower-classifier/actions/workflows/tests.yml/badge.svg)
![security](https://github.com/nataliagalanalv/flower-classifier/actions/workflows/security.yml/badge.svg)

Image classifier for the [Oxford 102 Flowers](https://www.robots.ox.ac.uk/~vgg/data/flowers/102/) dataset, built with PyTorch. Compares a convolutional neural network trained from scratch against transfer learning with ResNet18 (feature extraction and fine-tuning).

**Best result: 87.87% accuracy on the held-out test set**, using a fine-tuned ResNet18 (last residual block unfrozen). See [`docs/results.md`](./docs/results.md) for the full experiment log and [`docs/analysis_results.md`](./docs/analysis_results.md) for the write-up of findings and conclusions.

## Quick start: classify an image

1. Install the project (see [Setup](#setup)).
2. Download `best_resnet18_finetune.pth` from the [latest release](https://github.com/nataliagalanalv/flower-classifier/releases/latest) and place it in the `outputs/` folder. The SHA256 of the file is listed in the release notes, so you can verify the download.
3. Run the predictor on any image:
```powershell
   python -m flower_classifier.predict photo.jpg
```

Example output (top-5 predictions, with the model's confidence):

```
pink primrose             86.8%
petunia                   5.2%
bougainvillea             0.9%
pelargonium               0.7%
camellia                  0.5%
```

Use `--top-k N` to change how many classes are shown and `--checkpoint PATH` to use a different checkpoint.

> The percentages are the model's softmax confidence, not a calibrated probability of being right: neural networks tend to be more confident than their accuracy justifies, and an image that is not a flower will still get a prediction.

## Project structure

```
flower-classifier/
├── .github/
│   └── workflows/
│       ├── tests.yml              # CI: runs pytest on every push to main and on pull requests
│       ├── security.yml           # CI: Trivy image scan and Checkov scans (Dockerfile, workflows, Terraform), all blocking
│       └── terraform.yml          # CI: terraform fmt -check, init -backend=false and validate on infra/
├── .dockerignore                  # keeps the Docker build context small (excludes data/, outputs/, venv, tests, docs, infra/ and any Terraform state)
├── Dockerfile                     # image of the web app: python:3.14-slim, CPU-only PyTorch, non-root user, HEALTHCHECK
├── pyproject.toml                 # package metadata and dependencies (src-layout, setuptools)
├── src/
│   └── flower_classifier/
│       ├── __init__.py
│       ├── explore_data.py        # quick, raw dataset exploration
│       ├── data_setup.py          # dataloaders for all models: train/val (+ test on request), size set via img_size
│       ├── transforms.py          # train (augmentation) and eval transforms, ImageNet normalization
│       ├── model.py               # SimpleCNN architecture (from scratch)
│       ├── model_transfer.py      # ResNet18 builders (feature extraction / fine-tuning) + checkpoint loader
│       ├── class_names.py         # class index -> flower name mapping
│       ├── engine.py              # shared train_one_epoch() and evaluate() loops
│       ├── train.py               # unified training CLI: --model cnn | resnet18-fe | resnet18-ft
│       ├── evaluate.py            # final, one-time evaluation on the test split
│       ├── confusion_analysis.py  # confusion matrix, per-class accuracy, hardest classes
│       ├── predict.py             # classify one image and print the top-5 flower names
│       └── resources/
│           ├── cat_to_name.json          # class index -> flower name (see "Notes on data sources")
│           └── LICENSE-cat_to_name.txt   # license notice for that file
├── app/                            # FastAPI web app: upload an image, get the top predictions
│   ├── main.py                     # API: GET /, GET /health, POST /predict (model loaded once at startup)
│   ├── model_store.py              # optional download of the checkpoint from S3, with SHA-256 verification
│   ├── static/
│   │   ├── app.js                  # page logic: JavaScript with JSDoc types, no build step
│   │   └── style.css
│   └── templates/
│       └── index.html              # the web page
├── infra/                          # Terraform: model bucket, ECR repository, task and execution IAM roles
│   ├── versions.tf                 # Terraform and AWS provider version constraints
│   ├── providers.tf                # provider region and default tags
│   ├── s3.tf                       # model bucket: private, encrypted, versioned, lifecycle rules
│   ├── ecr.tf                      # image repository: immutable tags, scan on push
│   ├── iam.tf                      # task role (reads one S3 object) and execution role
│   └── .terraform.lock.hcl         # pinned provider version (state and plan files are gitignored)
├── docs/
│   ├── images/                     # screenshots used as evidence in the docs
│   ├── analysis_results.md
│   ├── aws_manual_deployment.md    # manual proof of concept on ECS Fargate: setup, evidence, lessons
│   ├── results.md
│   ├── security.md
│   └── testing.md
├── tests/                          # pytest suite
│   ├── test_api.py                 # FastAPI endpoints with a fake model (valid/invalid input, startup failures)
│   ├── test_class_names.py         # idx_to_name mapping logic
│   ├── test_engine.py              # train_one_epoch / evaluate on toy data (weight updates, modes, exact metrics)
│   ├── test_gpu.py                 # engine on CUDA (skipped when no GPU is available)
│   ├── test_model.py               # SimpleCNN output shape
│   ├── test_model_store.py         # S3 download and SHA-256 check with a fake S3 client (no network, no AWS)
│   ├── test_model_transfer.py      # ResNet18 layer freezing + output shape
│   ├── test_predict.py             # predict_top_k with a fake model (ordering, probabilities, non-RGB images)
│   ├── test_train.py               # model registry, CLI parsing and main() wiring
│   └── test_transforms.py          # output shapes, determinism, normalization
├── data/                           # dataset (downloaded automatically, gitignored)
└── outputs/                        # checkpoints (.pth, gitignored; published as a GitHub Release) and confusion_matrix.png
```

## Setup

Tested with Python 3.14 on Windows 11 with an NVIDIA GPU (CUDA 12.6). The CI runs on Ubuntu with CPU-only PyTorch, also on Python 3.14.

1. Create and activate a virtual environment:
```powershell
   python -m venv venv
   venv\Scripts\Activate.ps1
```

2. Install PyTorch with CUDA support **first**, using the official selector at [pytorch.org/get-started/locally](https://pytorch.org/get-started/locally/) — the exact command depends on your GPU driver's supported CUDA version. Example:
```powershell
   pip3 install torch torchvision --index-url https://download.pytorch.org/whl/cu126
```
   > `pyproject.toml` declares `torch` and `torchvision` as dependencies but cannot choose between the CPU and CUDA builds. If they are not installed beforehand, pip will install its default build, which may be CPU-only. Verify your install with:
   > ```python
   > import torch
   > print(torch.__version__, torch.cuda.is_available())
   > ```

3. Install the project and its dependencies as an editable package (needed for the internal imports to resolve and for running modules with `python -m`). The `dev` extra adds `pytest` and the HTTP client used to test the API; the `api` extra adds FastAPI, the `uvicorn` server and `boto3` (used to load the model from S3) for the [web app](#web-app):
```powershell
   pip install -e ".[dev,api]"
```

## Training and evaluation

Run these from the project root. The dataset downloads automatically on first run into `data/`.

```powershell
# 1. (Optional) Explore the raw dataset
python -m flower_classifier.explore_data

# 2. Train a model. Choose one with --model:
python -m flower_classifier.train --model cnn           # CNN from scratch
python -m flower_classifier.train --model resnet18-fe   # ResNet18, backbone frozen (feature extraction)
python -m flower_classifier.train --model resnet18-ft   # ResNet18, layer4 unfrozen (fine-tuning)

# 3. Evaluate the fine-tuned model on the held-out test split
python -m flower_classifier.evaluate

# 4. Error analysis: confusion matrix, per-class accuracy, hardest classes
python -m flower_classifier.confusion_analysis
```

Each model has its own defaults (epochs, learning rate, weight decay), which can be overridden with `--epochs`, `--lr`, `--weight-decay` and `--output-dir`. Run `python -m flower_classifier.train --help` for the details.

`evaluate` and `confusion_analysis` read `outputs/best_resnet18_finetune.pth` by default (`--checkpoint` to change it): either train it with `--model resnet18-ft` or download it from the release.

> No random seed is fixed in this project, so retraining gives slightly different numbers from those in `docs/results.md`.

## Web app

A small FastAPI server wraps the same model: open a page, upload a photo and see the top predictions. It needs the `api` extra (see [Setup](#setup)) and the checkpoint `outputs/best_resnet18_finetune.pth` (see [Quick start](#quick-start-classify-an-image)), or the S3 settings described [below](#loading-the-model-from-s3-optional).

```powershell
uvicorn app.main:app
```

Run it from the project root and open <http://127.0.0.1:8000>. The interactive API documentation that FastAPI generates is at <http://127.0.0.1:8000/docs>. Add `--reload` while developing.

| Endpoint | What it does |
| --- | --- |
| `GET /` | The web page: upload an image and see the ranked predictions. |
| `GET /health` | `{"status": "ok", "model_loaded": true}`. Meant for health checks. |
| `POST /predict?top_k=5` | Takes an image as multipart form data (field `file`) and returns the top-k predictions as JSON. `top_k` goes from 1 to 102 (default 5). |

Example, from the command line (probabilities rounded here):

```powershell
curl.exe -F "file=@photo.jpg" "http://127.0.0.1:8000/predict?top_k=3"
```

```json
{"predictions": [{"name": "barbeton daisy", "probability": 0.8558}, {"name": "carnation", "probability": 0.0334}, {"name": "tree mallow", "probability": 0.0151}]}
```

Errors: `400` if the file is not a valid image, `422` if `top_k` is out of range or the file is missing, `503` if the model is not loaded.

The model is loaded once, when the server starts. If the checkpoint is missing or cannot be loaded, the server refuses to start and the message says which file it looked for. To use a checkpoint stored elsewhere, set the `CHECKPOINT_PATH` environment variable (in PowerShell: `$env:CHECKPOINT_PATH = "path\to\file.pth"`).

### Loading the model from S3 (optional)

Instead of a local file, the server can download the checkpoint from a private S3 bucket when it starts. This is how the [AWS deployment](#aws-deployment-manual-proof-of-concept) gets its model, so the model never has to be part of the container image.

| Variable | Meaning |
| --- | --- |
| `MODEL_S3_BUCKET` | Name of the bucket. The download happens only if **both** this and `MODEL_S3_KEY` are set; otherwise the local file is used as described above. |
| `MODEL_S3_KEY` | Key (path) of the checkpoint inside the bucket. |
| `MODEL_SHA256` | Optional but recommended: the expected SHA-256 of the file. If it does not match, the downloaded file is deleted and the server refuses to start. |
| `CHECKPOINT_PATH` | Where the checkpoint is read from, and where the download is saved. In the container use `/tmp/model.pth`: the app runs as a non-root user and cannot write to `/app`. |
| `AWS_REGION` | Region used by `boto3`. |

To get the hash of the file:

```powershell
Get-FileHash "outputs\best_resnet18_finetune.pth" -Algorithm SHA256
```

Any problem while downloading, verifying or loading the file stops the server at startup instead of letting it run without a model. The checkpoint is loaded with `weights_only=True`.

Credentials come from the standard `boto3` credential chain. On AWS, the ECS task role provides them. Locally, any of the usual methods works. If you signed in with `aws login`, `boto3` also needs `pip install "botocore[crt]"`; it is not a project dependency, because in the cloud the role provides the credentials.

## Docker

The web app can also run in a container, so it works the same on any machine with Docker. It needs the checkpoint `outputs/best_resnet18_finetune.pth` (see [Quick start](#quick-start-classify-an-image)), which is deliberately **not** baked into the image.

```powershell
docker build -t flower-classifier .
docker run --rm -p 8000:8000 -v "${PWD}\outputs:/models" -e CHECKPOINT_PATH=/models/best_resnet18_finetune.pth flower-classifier
```

On Linux or macOS, replace the volume with `-v "$(pwd)/outputs:/models"`. Then open <http://localhost:8000>; the endpoints are the ones described in [Web app](#web-app).

| Flag | Purpose |
| --- | --- |
| `--rm` | Remove the container when it stops. |
| `-p 8000:8000` | Publish the container port on your machine. |
| `-v ...:/models` | Mount your local `outputs/` folder inside the container. |
| `-e CHECKPOINT_PATH=...` | Tell the app where the model file is. |

Without the checkpoint, the container exits at startup with a `Checkpoint not found` error, same as running the server locally.

Design decisions:

- **Base image:** `python:3.14-slim`, the same Python version as the CI.
- **CPU-only PyTorch:** installed from the PyTorch CPU index to keep the image smaller (about 445 MB compressed, about 2 GB on disk).
- **Model outside the image:** it is provided at runtime, from a mounted folder or from S3, so a new model does not require rebuilding the image.
- **Non-root user:** the app does not run as root inside the container.
- **Health check:** a `HEALTHCHECK` calls `/health` with Python (the slim image has no `curl`). `--start-period=30s` leaves time to load PyTorch and the model; `docker ps` shows `(healthy)` once the app answers.
- **`.dockerignore`:** keeps the build context at about 66 KB instead of 660+ MB (dataset, checkpoints, virtual environment, tests and docs are excluded). It also excludes `infra/` and any Terraform state: before that rule existed, the state file and the AWS provider binary (about 829 MB of context) ended up in a local image, see [`docs/security.md`](./docs/security.md#build-context-leak).
- **Targeted OS patch:** a single `apt-get install --only-upgrade` step upgrades only the base-image packages that already have a fix when the base image tag has not picked it up yet (`zlib1g`, `libzstd1` and OpenSSL; see [Vulnerability scanning](#vulnerability-scanning)).

### Vulnerability scanning

The image is scanned with [Trivy](https://trivy.dev/) v0.76.1, run from its official container image. The image is exported to a file first, so the scanner does not need access to the Docker socket. Build without cache so an old cached layer does not keep outdated dependency versions:

```powershell
docker build --no-cache -t flower-classifier .
docker save flower-classifier:latest -o $env:TEMP\scan\flower-classifier.tar
docker run --rm -v "$env:TEMP\scan:/scan:ro" -v trivy-cache:/root/.cache/ ghcr.io/aquasecurity/trivy:0.76.1 image --input /scan/flower-classifier.tar --scanners vuln --severity HIGH,CRITICAL --timeout 30m
```

Results (HIGH and CRITICAL only; date of the last scan: 2026-12-04):

| | Initial | After Pillow 13 | After removing `pip` and `setuptools` | After upgrading `zlib1g` and `libzstd1` | After upgrading OpenSSL |
| --- | --- | --- | --- | --- | --- |
| Python packages | 37 (5 critical) | 9 (0 critical) | 0 | 0 | 0 |
| Pillow | 28 | 0 | 0 | 0 | 0 |
| Debian base image | 44 (no fix available) | 44 (no fix available) | 44 (no fix available) | 53 (no fix available) | 47 (no fix available) |

Five changes removed the fixable findings. Upgrading Pillow to 13.0.0 fixed 28 of them (Pillow decodes the images users upload). The remaining 9 were in packaging tools that the running app does not need, so the `Dockerfile` uninstalls `pip` and `setuptools` after installing the project. The trade-off is that nothing can be installed inside a running container, which is the normal practice for immutable images. The image must also be built without a stale cache (`--no-cache`), as CI does by building from scratch. The last three changes were `zlib1g`, `libzstd1` and OpenSSL, described below.

The Debian findings are in the base image (Debian 13.8, 87 packages) and none of them has a fixed version listed. The 47 findings correspond to 11 distinct vulnerabilities (CVE IDs) that Trivy repeats across the binary packages built from the same source package: four `util-linux` CVEs in nine packages (36 findings), one `ncurses` CVE in four packages, three `sqlite` CVEs, one `acl` CVE, one `systemd` CVE in two packages and one `perl` CVE, the only one whose status is `fix_deferred` and not `affected`. The count went from 44 to 47, then to 53 and back to 47 between the scans in the table; the scans were done at different times, and the vulnerability database and the base image change over time. The increase from 47 to 53 came from two OpenSSL vulnerabilities, each reported in three packages, which disappeared once their fixed packages were installed. The findings were not analysed one by one. Whether any of them is reachable from this application has not been assessed. A scan reports known vulnerabilities in packages; it does not by itself prove security or regulatory compliance.

**A fixable finding is not an accepted risk.** After the table above was first built, CI started failing on HIGH findings for which Debian had already published a fixed package that the base image tag had not picked up yet. It happened three times: `zlib1g` (2026-11-12), then (2026-11-30) `libzstd1`, then (2026-12-04) OpenSSL (`libssl3t64`, `openssl`, `openssl-provider-legacy`). The two OpenSSL vulnerabilities had been counted among the findings with no fix, and later got one. Because they had a fix, these findings were not covered by the accepted risk for the findings without one: the `Dockerfile` upgrades only those packages with `apt-get install --only-upgrade`. A targeted upgrade changes a few named packages and is easy to review; a blanket `apt-get upgrade` would change an unpredictable set of packages on every build. The line becomes redundant when the base image ships the fixed packages and should be reviewed then. The three cases also show a known gap: with no scheduled scan, a new fix or CVE is only noticed on the next change (see [`docs/security.md`](./docs/security.md)).

The same scan helped to find a different problem: a Trivy row for the Terraform provider binary showed that the Terraform state and the provider had been copied into a local image. It was fixed in `.dockerignore` (see [`docs/security.md`](./docs/security.md#build-context-leak)).

The scan is blocking in CI (`security.yml`, job `trivy-image`): it builds the image from scratch, scans it with `--severity HIGH,CRITICAL --ignore-unfixed` and fails with exit code 1 if it finds anything. `--ignore-unfixed` hides findings that have no patched version yet, since nothing can be done about them in this repository. That is why the Debian findings above do not block the pipeline: they are an accepted risk, to be reviewed when the base image changes. The local command above does not use `--ignore-unfixed`, so it shows everything. The Trivy version is fixed (v0.76.1) and the GitHub Actions are pinned by commit SHA.

To verify the gate, [PR #9](https://github.com/nataliagalanalv/flower-classifier/pull/9) (closed, never merged) pinned the vulnerable Pillow 12.3.0 on purpose: the `security` check failed with exit code 1 and the Pillow findings, while `tests` passed.

![Pull request blocked by the Trivy scan](docs/images/trivy-gate-blocked.png)

![Trivy log: scan fails with exit code 1](docs/images/trivy-gate-blocked-log.png)

### Configuration scanning

[Checkov](https://www.checkov.io/) 3.4.0 checks the `Dockerfile`, the GitHub Actions workflows and the Terraform code in `infra/` against its built-in rules (for example: a `HEALTHCHECK` exists, the container does not run as root, the base image is not `latest`, the workflow token has restricted permissions). Trivy looks at what is inside the image; Checkov looks at how the image and the pipeline are configured. It runs from its official container image, pinned by digest, in three separate steps (one per target):

```powershell
docker run --rm --volume "${PWD}:/src:ro" --workdir /src bridgecrew/checkov@sha256:ece5efac4443084ca273072909985dce988a81e8cc94faa305aeda0df27c68f9 --file /src/Dockerfile
docker run --rm --volume "${PWD}:/src:ro" --workdir /src bridgecrew/checkov@sha256:ece5efac4443084ca273072909985dce988a81e8cc94faa305aeda0df27c68f9 --directory /src/.github/workflows
docker run --rm --volume "${PWD}:/src:ro" --workdir /src bridgecrew/checkov@sha256:ece5efac4443084ca273072909985dce988a81e8cc94faa305aeda0df27c68f9 --framework terraform --directory /src/infra
```

The first run reported two findings, both fixed:

| Check | Where | Fix |
| --- | --- | --- |
| `CKV_DOCKER_2` (no `HEALTHCHECK`) | `Dockerfile` | Added a `HEALTHCHECK` on `/health`. |
| `CKV2_GHA_1` (no top-level permissions) | `tests.yml` | Added `permissions: contents: read`. |

Current result: `Dockerfile` 99 passed, 0 failed; workflows 96 passed, 0 failed; Terraform 52 passed, 0 failed, 5 skipped. The first run on `infra/` reported six failed checks; each was either fixed in the code or skipped. The five skips are inline `#checkov:skip` comments with a reason each, listed in [`docs/security.md`](./docs/security.md#infrastructure-as-code-terraform). The job is blocking in CI. The two checks added with Terraform (formatting and the Checkov step on `infra/`) have not been tested with a deliberately failing pull request yet.

The gate was verified with a negative test: [PR #13](https://github.com/nataliagalanalv/flower-classifier/pull/13) (closed, never merged) removed the `HEALTHCHECK` and the `checkov` job failed with `CKV_DOCKER_2`, while `tests` and `trivy-image` passed.

![Pull request blocked by the Checkov scan](docs/images/checkov-gate-blocked.png)

![Checkov log: CKV_DOCKER_2 failed](docs/images/checkov-gate-blocked-log.png)

A first version of the job passed both targets in a single command and silently scanned only the workflows: the CI log had no `dockerfile scan results` block, so removing the `HEALTHCHECK` did not fail the check. It was found because the negative test stayed green, and fixed in [PR #14](https://github.com/nataliagalanalv/flower-classifier/pull/14) by splitting the scan into one step per target. A green check does not show what was scanned, so the job log is part of the review.

A clean result means the rules Checkov knows passed; it does not prove the pipeline is secure or compliant. For example, pinning actions by commit SHA is done by hand here, and no rule about it appeared in the output.

Accepted risks, known gaps and next steps are documented in [`docs/security.md`](./docs/security.md).

## AWS deployment (manual proof of concept)

The container was run once on **Amazon ECS with Fargate**, built by hand in the AWS console in region `eu-south-2` (Spain), as a rehearsal before writing it as Terraform. The image came from a private ECR repository and the model from a private S3 bucket through an IAM task role, with no access keys anywhere. The model file was verified against its SHA-256 hash before loading. The API answered `/health` and `/predict` from a single allowed IP address, and the compute, network and logging resources were destroyed the same evening (the ECR repository, the S3 bucket and the IAM roles were kept at first, and later replaced by the Terraform version described in the next section).

| | |
| --- | --- |
| Compute | ECS cluster on Fargate, one standalone task, 1 vCPU and 3 GiB |
| Image | Private ECR repository, immutable tags, image `0.1.0` |
| Model | Private S3 bucket (SSE-S3, versioning, all public access blocked), downloaded at startup |
| Permissions | A task role that can read **one** S3 object, and a separate execution role for pulling the image and sending logs |
| Network | Default VPC, public IP, security group allowing TCP 8000 from one `/32` address only |
| Logs | CloudWatch Logs, 1 week retention |
| Cost | About 0.04 US$ estimated for the whole account up to 2026-11-17, covered by credits |

It is a rehearsal, not a production setup: HTTP only, no load balancer, no authentication. Four things went differently from expected (a wrong security group preselected by the console, a log group created by default settings, a Docker login problem on Windows, and local versus ECS credentials), and they are documented with their fixes. The full write-up, with the IAM policies, the evidence and the limitations, is in [`docs/aws_manual_deployment.md`](./docs/aws_manual_deployment.md). The base layer is now Terraform (next section); the network and the ECS service are next, then CI/CD with GitHub Actions and OIDC, then monitoring.

## Infrastructure as code (Terraform)

The base layer of the AWS test is written in Terraform in [`infra/`](./infra): the private S3 bucket for the model, the ECR repository, the IAM task role (it can read **one** S3 object) and the execution role. The manual versions of these resources were deleted after checking that the SHA-256 of the model in the bucket matched the local file, and recreated from this code.

| | |
| --- | --- |
| Tooling | Terraform >= 1.17 (tested with 1.17.3), AWS provider `~> 6.0`; the lock file pins the exact provider version and is committed |
| Bucket | All public access blocked, SSE-S3, versioning, lifecycle rules (old versions expire after 90 days, incomplete uploads after 7) |
| ECR | Immutable tags, scan on push, AES256 encryption |
| IAM | Task role limited to `s3:GetObject` on one object ARN; trust policies limited with `aws:SourceAccount` and `aws:SourceArn` |
| State | A local file, never committed (gitignored, and excluded from the Docker build context) |
| Checks | `terraform fmt -check`, `init -backend=false` and `validate` in CI (`terraform.yml`); Checkov on `infra/` in `security.yml`. A second `plan` after `apply` shows "No changes" |

To run it (from `infra/`, signed in with `aws login` as an IAM user, not as root):

```powershell
terraform init
terraform fmt -check -recursive
terraform validate
terraform plan -out=tfplan
terraform apply tfplan
```

Read the plan before applying it. The plan output contains the AWS account ID, so do not paste it in public places.

Not done yet: remote state (it is a local file, with no locking), a VPC of its own, the log group and the ECS service, and `plan` in CI (the pipeline has no AWS credentials until OIDC is set up). The accepted skips and the open points are in [`docs/security.md`](./docs/security.md#infrastructure-as-code-terraform).

## Approach summary

| Approach | Trainable params | Val Accuracy | Test Accuracy |
| --- | --- | --- | --- |
| CNN from scratch | ~11.2M (100%) | 37.65% | — |
| ResNet18 feature extraction | 52,326 (0.47%) | 79.22% | — |
| **ResNet18 fine-tuning** (`layer4` + `fc`) | 8,446,054 (~75%) | 90.78% | **87.87%** |

Full breakdown, per-class accuracy, and the most frequent misclassifications are in [`docs/results.md`](./docs/results.md). Interpretation of why transfer learning wins here, the effect (or lack thereof) of weight_decay, and dataset-imbalance caveats are in [`docs/analysis_results.md`](./docs/analysis_results.md).

## Testing

The project includes a pytest suite (71 tests) covering model architecture shapes, layer freezing in transfer learning, the class-index-to-name mapping, the training/evaluation loops (`engine.py`), the image transforms, top-k prediction, the model registry and CLI of `train.py`, the FastAPI endpoints (valid and invalid requests, startup failures) and the model download from S3 (correct hash, wrong hash, no hash configured, and the server startup with and without S3 settings). It does not run real training (slow, non-deterministic, needs the dataset); instead, the loops are tested on tiny synthetic data and fake models, the API tests use a fake model, and the S3 tests use a fake S3 client, so they need no checkpoint, no network and no AWS account. See [`docs/testing.md`](./docs/testing.md) for the full rationale, a breakdown of each test and what is not covered.

Run the suite from the project root:

```powershell
pytest -v
```

The same suite runs automatically on GitHub Actions for every push to `main` and every pull request, in a clean environment with CPU-only PyTorch. The `security` workflow (Trivy and Checkov, see [Docker](#docker)) and the `terraform` workflow (formatting and validation of `infra/`) run on the same events.

## Notes on data sources

- Class names (flower species) come from a community-maintained `cat_to_name.json` mapping, not an official torchvision/Oxford source — treat names as approximate; the numeric class index (0–101) is the reliable reference. See [`docs/analysis_results.md`](./docs/analysis_results.md) for a known inconsistency found in this file.
- The `cat_to_name.json` file originates from Udacity's [`aipnd-project`](https://github.com/udacity/aipnd-project) repository, released under the MIT license. The license notice is kept in [`src/flower_classifier/resources/LICENSE-cat_to_name.txt`](./src/flower_classifier/resources/LICENSE-cat_to_name.txt). 