## Project Tests
 
Summary of the automated tests of the flower classifier: what was decided to test, why, which tools were used and how the tests evolved with the rest of the project. For the results of the model itself, see [results.md](./results.md) and [analysis_results.md](./analysis_results.md).
 
## Goal
 
The tests do not evaluate whether the model "gets flowers right". That evaluation already lives, manually and documented, in `evaluate.py` and `confusion_analysis.py`. The automated tests protect the **engineering layer**: that the model architectures, the freezing/unfreezing of layers in transfer learning, the training and evaluation loops, the image transforms, the prediction of one image, the `train.py` configuration, the web API endpoints, the model download and integrity check, and helper logic (such as the index → flower name mapping) behave exactly as designed, every time someone changes the code.
 
## Philosophy: what is tested and what is not
 
**Real training does not happen in the tests.** Training a model on the real dataset:
 
- Is slow (minutes or hours), so nobody would run it before every commit.
- Is not deterministic: the weights change on every run (no random seed was fixed in this project, see `analysis_results.md`).
- Needs the dataset downloaded and, ideally, a GPU.
But the **logic** of training is tested, with toy data and fake pieces that make the tests fast and deterministic: the one-epoch loop and the evaluation (`engine.py`) and the wiring between configuration, arguments and checkpoints (`train.py`).
 
**What is tested:**
 
- **Model architecture** (output shape for a given input shape).
- **Freezing/unfreezing of parameters** in transfer learning, because a mistake here raises no exception: the model would silently train worse, and without a test it would take hours to notice.
- **The training and evaluation loops**, because mistakes such as forgetting `optimizer.step()`, leaving the model in the wrong mode (`train`/`eval`) or averaging the loss wrongly raise no exception and only show up in the metrics.
- **Image transforms**, because training and evaluating with different normalisations degrades the model without any warning.
- **Predicting one image** (`predict_top_k`), including images uploaded by users (grayscale, with transparency).
- **The `train.py` configuration**: model registry, command-line arguments and checkpoint saving.
- **The web API (`app/main.py`)**: what each endpoint answers, that it rejects with the right status code anything that is not a valid image or a `top_k` out of range, and that the server **does not start** if the model cannot be loaded.
- **Downloading the model from S3 and checking its hash (`app/model_store.py`)**: that the right object is requested, that a correct hash is accepted, that a wrong hash raises an error and leaves no file behind, and that the application does not touch S3 when it is not configured to. All of this runs against a fake S3 client, with no network and no AWS account.
- **Pure logic with no side effects** (the index → flower name mapping), because it is deterministic and easy to isolate.
The general idea: a test suite does not aim for 100% coverage; it aims to protect the places where a mistake would be expensive or invisible at a glance.
 
## Techniques: toy data and fake pieces
 
To test code that normally depends on real data, a GPU or long training runs, the tests replace those pieces with tiny versions whose behaviour is known in advance:
 
- **Toy data:** 32 points with two features, separable by a straight line (the class is the sign of the first feature). A correct loop has to learn them. They are delivered through a normal `DataLoader`, like the real data.
- **Fake models:** `FixedLogits` (always returns the same 102 values, to test `predict_top_k` without loading the real network) and a linear model with zero weights whose output is constant (to compute the expected loss and accuracy by hand).
- **Spies:** `GradModeSpy` is a model that records, on every `forward`, whether autograd was active. This is how the tests check that `evaluate` runs under `@torch.no_grad()`.
- **A fake S3 client:** `FakeS3` has the same `download_file(bucket, key, filename)` method as the boto3 client, but writes known bytes to the destination and records the call, so the tests can check which bucket, key and path were requested. A fake loader (`fake_loader`, which returns an `nn.Identity()`) replaces the real model loading in the startup tests that need the application to start.
- **`monkeypatch`:** pytest fixture that replaces something (a function, a dictionary, `sys.argv`, `boto3.client` as seen from `model_store`) only during one test and restores it afterwards. It makes it possible to run `main()` of `train.py` with fake data and fake training steps, and to use `FakeS3` without any network or credentials.
- **`tmp_path`:** pytest fixture that gives a new temporary folder per test, to save checkpoints without dirtying the project.
- **`@pytest.mark.parametrize`:** runs the same function with several values; each one is a separate test.
- **`skipif`:** skips the GPU tests if CUDA is not available, without counting them as failed.
- **FastAPI `TestClient`:** sends requests to the application without starting a server or opening ports. Used inside a `with` block, it also runs startup and shutdown (`lifespan`), just as `uvicorn` does.
- **Images created in memory:** the API tests generate their images with Pillow and `io.BytesIO`, leaving no files in the repository. For the corrupt image, a valid image is cut in half.
- **`monkeypatch.setenv`, `monkeypatch.delenv` and `pytest.raises`:** `setenv`/`delenv` change or remove environment variables (`CHECKPOINT_PATH`, `MODEL_S3_BUCKET`, `MODEL_S3_KEY`, `MODEL_SHA256`) only during one test; `pytest.raises` checks that a block raises a specific exception (and, with `match`, that the message contains some text).
## A refactor that came out of testing: `class_names.py`
 
The function `idx_to_name` (which translates the numeric class index 0–101 into its flower name) originally lived **inside `confusion_analysis.py`**, mixed with model loading and inference over the whole test set.
 
Importing that function to test it would have triggered, as a side effect, the full loading of a deep learning model and the evaluation of thousands of images, which is exactly what this project's testing philosophy avoids. So it was extracted into its own module, `class_names.py`, which only contains the loading of the names JSON and the mapping function. `confusion_analysis.py` now imports it from there.
 
This is a concrete illustration of how testing can influence the design of the code, not only verify it afterwards.
 
## A real bug, found by a test
 
While writing `test_offset_is_applied_correctly`, it was assumed that torchvision index `49` corresponded to "petunia", because that is how it appeared in the results analysis ("petunia, class 50"). The test failed: `idx_to_name(49)` returned `"common dandelion"`, not `"petunia"`.
 
The cause was not in `idx_to_name` but in the test itself: the "class 50" labels in `results.md` already printed torchvision's raw index (with no extra adjustment), and the +1 adjustment used to look up the JSON (`cat_to_name["51"]`) already happens **inside** `idx_to_name`. In other words, to get "petunia" the call had to be `idx_to_name(50)`, not `idx_to_name(49)`. After fixing the input value of the test, the whole suite passed.
 
This case is documented explicitly because it shows the real value of a test: it does not only confirm that the code works, it also forces you to check that your own assumptions about the data are correct.
 
## A test that did not check what it claimed
 
The first version of the `evaluate` test checked that, after calling it, `p.grad is None` for all parameters, and it was presented as proof that `evaluate` runs under `@torch.no_grad()`. It was not: `.grad` is only filled when `backward()` is called, so that test would have passed even if `evaluate` had no `no_grad`, as long as it did not call `backward()`. What it really checked was that `evaluate` does not accumulate gradients.
 
It was replaced by `test_evaluate_runs_without_autograd`, which uses a "spy" model (`GradModeSpy`) that records whether autograd was active during each `forward`. When `@torch.no_grad()` is removed from `evaluate`, the new test fails with `[True, True, True, True]` in the spy's list (see the section further below), and the old one would not have failed.
 
The lesson is the same as in the previous case: a test must be able to fail for the right reason, and it is worth checking that it does.
 
## Design decisions that the tests pin down: fail at startup
 
If the checkpoint does not exist or cannot be loaded, the application **does not start**: the exception leaves `lifespan` and `uvicorn` ends with `Application startup failed`. This is deliberate. A service that starts without a model would be alive but useless, whereas one that fails at startup is noticed immediately by any container platform (which can restart it or mark it as failed).
 
The same rule applies to the integrity check of the model downloaded from S3. If `MODEL_SHA256` is set and the downloaded file does not match, `download_checkpoint` raises `RuntimeError("Checksum mismatch ...")` and deletes the file, and the application does not start. A corrupt or tampered model is never loaded.
 
Four tests pin this down:
 
- The two startup tests in `test_api.py` check, with `pytest.raises`, that entering the `TestClient` raises `FileNotFoundError` (missing checkpoint) or the loader's error (checkpoint that cannot be loaded). The exception is raised on entry, before any request can be made, so these tests do not use the `client` fixture, which already starts the application with a valid checkpoint. The `model_loaded` check in `/health` remains as a safety net.
- `test_download_with_incorrect_hash_fails` and `test_lifespan_fails_with_incorrect_hash` in `test_model_store.py` check the hash mismatch, once on the download function alone and once through the application startup. Both also check that no file remains at the destination.
## The tests, file by file
 
### `tests/test_model.py`: `SimpleCNN` (CNN from scratch)
 
Checks that, given an input tensor `[batch, 3, 128, 128]`, the model returns `[batch, num_classes]`:
 
| Test | What it checks |
| --- | --- |
| `test_output_shape_matches_num_classes` | Default case: batch 1, 102 classes → `[1, 102]`. |
| `test_output_shape_with_different_batch_size` | Batch of 4 → `[4, 102]`; confirms it generalises to any batch size. |
| `test_output_shape_with_different_num_classes` | `num_classes=10` → `[1, 10]`; confirms the final layer adapts and is not fixed to 102. |
 
### `tests/test_model_transfer.py`: ResNet18 (feature extraction and fine-tuning)
 
Protects the part of the code where a failure would be invisible without a test.
 
| Test | What it checks |
| --- | --- |
| `test_feature_extractor_only_trains_fc_layer` | In feature extraction, `requires_grad` is `True` only for the `fc.` parameters and `False` for the rest. |
| `test_feature_extractor_trainable_param_count` | The exact number of trainable parameters: 52,326. A specific number on purpose: if which layers are frozen changes by accident, this test catches it even if the previous one did not. |
| `test_finetune_unfreezes_layer4_and_fc_only` | In fine-tuning, `requires_grad` is `True` for `layer4.` and `fc.`, and `False` for `conv1.`, `bn1.`, `layer1.`, `layer2.`, `layer3.`. Unfreezing the wrong layer raises no error: training would still work, only worse, and the difference would only show when comparing metrics hours later. |
| `test_output_shape_matches_num_classes` | Output shape of the fine-tuning model with a 224x224 input → `[1, 102]`. |
 
> Technical note: this file needs an internet connection the first time it runs, because `resnet18(weights=...)` downloads the pretrained ImageNet weights if they are not in the local cache.
 
### `tests/test_class_names.py`: index → flower name mapping
 
| Test | What it checks |
| --- | --- |
| `test_known_index_returns_a_name` | A valid index returns a real name, not the fallback value. |
| `test_offset_is_applied_correctly` | The index offset (torchvision 0–101 → JSON keys "1"–"102") is applied correctly. See the documented bug above. |
| `test_unknown_index_falls_back_to_placeholder` | An out-of-range index raises no exception and returns `"clase_<idx>"`. |
 
### `tests/test_engine.py`: training and evaluation loops
 
Uses the toy problem (32 separable points, an `nn.Linear(2, 2)`, SGD) and a zero-weight model for the exact values. It needs no dataset, GPU or internet.
 
| Test | What it checks |
| --- | --- |
| `test_train_one_epoch_updates_weights` | After one epoch, at least one parameter changed. If training changed none (for example, by forgetting `optimizer.step()`), it fails. |
| `test_evaluate_does_not_update_weights` | `evaluate` leaves all parameters identical. If it touched them, it would be fitting the model on validation or test data. |
| `test_metrics_are_in_valid_range` | The loss is ≥ 0 and the accuracy is between 0 and 1. |
| `test_train_one_epoch_sets_train_mode` | A model in `eval` mode goes to `train` when `train_one_epoch` is called. Getting the mode wrong raises no error, but it changes the behaviour of Dropout and BatchNorm. |
| `test_evaluate_sets_eval_mode` | A model in `train` mode goes to `eval` when `evaluate` is called. |
| `test_model_can_overfit_toy_data` | After 30 epochs, the loss drops and the accuracy reaches 1.0. It is the whole-system check: if the loop, the loss and the optimizer are properly connected, a problem this easy is learned. |
| `test_evaluate_runs_without_autograd` | With the spy model, all `forward` calls made by `evaluate` happen with autograd disabled (`@torch.no_grad()`). |
| `test_evaluate_returns_exact_loss_and_accuracy` | With a constant-output model, 5 samples in batches of 2, 2 and 1, the loss and accuracy match the values computed by hand (≈ 0.5269 and 0.8). The uneven batches catch the mistake of averaging each batch's loss instead of computing the per-sample mean (which would give ≈ 0.4603). |
| `test_train_one_epoch_returns_exact_loss_and_accuracy` | The same for `train_one_epoch`, using an optimizer with `lr=0.0` so the model does not change during the epoch. |
 
### `tests/test_transforms.py`: image transforms
 
| Test | What it checks |
| --- | --- |
| `test_eval_transform_outputs_square_tensor` (128, 224) | From a non-square image (300×200), the output is `[3, img_size, img_size]`. |
| `test_train_transform_outputs_square_tensor` (128, 224) | The same for the training transform (with augmentation). |
| `test_eval_transform_is_deterministic` | The evaluation transform applied twice to the same image gives the same tensor. If it were random, test results would not be repeatable. |
| `test_train_transform_is_random` | Applied 10 times, the training transform gives at least one different result (a noisy image is used, because on a flat image the crops and flips would be indistinguishable). |
| `test_eval_transform_applies_imagenet_normalization` (0, 255) | An all-black or all-white image gives the value `(value − mean) / std` per channel, using the `IMAGENET_MEAN` and `IMAGENET_STD` constants from the code itself. |
| `test_eval_transform_matches_known_imagenet_values` (255, 0) | The same, but with hand-written values (for example, 2.2489 / 2.4286 / 2.6400 for white). It complements the previous test: if someone wrote a constant wrongly, the previous test (which uses the same constants) would not detect it, and this one would. |
 
### `tests/test_predict.py`: `predict_top_k`
 
Uses `FixedLogits`, a fake model that always returns the same logits (class 7 > class 3 > class 50), to test the logic without loading the real network or the checkpoint.
 
| Test | What it checks |
| --- | --- |
| `test_top_predictions_are_ordered_by_probability` | With `k=3`, the names come out in the expected order (classes 7, 3, 50) and translated with `idx_to_name`. |
| `test_returns_k_results` (1, 5) | It returns exactly `k` results. |
| `test_probabilities_are_valid_and_descending` | The probabilities are between 0 and 1, sorted from highest to lowest, and their sum does not exceed 1. |
| `test_accepts_non_rgb_images` (`L`, `RGBA`) | Grayscale and transparent images do not fail. Without the `convert("RGB")` in `predict_top_k`, the number of channels would not match the three normalisation means. |
| `test_predict_runs_on_device` (`cpu`, `cuda`) | Prediction works on CPU and, if a GPU is available, on CUDA too. |
 
### `tests/test_train.py`: configuration and wiring of `train.py`
 
It does not train anything. It checks the configuration and, running `main()` on a toy configuration, that the pieces are properly connected.
 
| Test | What it checks |
| --- | --- |
| `test_registry_contains_the_three_models` | The `MODELS` registry contains `cnn`, `resnet18-fe` and `resnet18-ft`. |
| `test_image_size_matches_each_model` | The CNN uses 128 and the two ResNets use `RESNET_INPUT_SIZE`. |
| `test_checkpoint_names_are_unique` | No checkpoint name is repeated across configurations. If two models shared a file, one would silently overwrite the other. |
| `test_finetune_uses_a_lower_lr_for_layer4_than_for_the_head` | In fine-tuning, `layer4` uses a learning rate ten times lower than the `fc` head, and each group contains exactly its own parameters. |
| `test_model_argument_is_required` | Without `--model`, the program ends with a usage error. |
| `test_unknown_model_is_rejected` | A model that is not in the registry is rejected. |
| `test_optional_arguments_default_to_none` | Without options, `--epochs`, `--lr` and `--weight-decay` are `None` (so the configuration decides) and `--output-dir` is `outputs`. |
| `test_arguments_are_parsed_with_the_right_types` | `--epochs 3` is an integer; `--lr 0.01` and `--weight-decay 0.0` are floats. |
| `test_defaults_come_from_the_model_config` | Without options, `main()` uses the epochs, image size, `lr` and `weight_decay` from the configuration. |
| `test_cli_overrides_replace_the_defaults` | `--epochs 2 --lr 0.5` replace the default values. |
| `test_zero_weight_decay_overrides_the_default` | `--weight-decay 0.0` replaces the default value (it is not confused with "not given"). This is why the code uses `is not None` and not `or`. |
| `test_best_checkpoint_follows_validation_accuracy` | With validation accuracies 0.5 / 0.7 / 0.6, the "best" checkpoint is the one from epoch 2 and the final one is from epoch 3. The fake weights are filled with the epoch number so that each file can be traced back to its epoch. |
| `test_output_directory_is_created` | If the output folder does not exist, it is created and contains both checkpoints. |
 
### `tests/test_api.py`: the web API (FastAPI)
 
Uses the `client` fixture: it creates an empty checkpoint in a temporary folder, points `CHECKPOINT_PATH` at it, replaces `load_finetuned_model` with a function that returns `FixedLogits`, and starts the application with `TestClient`. It needs no real checkpoint, dataset or internet. The request images are generated in memory.
 
| Test | What it checks |
| --- | --- |
| `test_health_reports_model_loaded` | `GET /health` answers 200 and `model_loaded` is `true`. |
| `test_get_index_returns_html` | `GET /` returns HTML containing the page title. |
| `test_get_static_app_js` | `GET /static/app.js` answers 200 and is served as JavaScript. It only checks that the type contains `javascript`, because the exact type may vary by system. |
| `test_post_receives_valid_image` | `POST /predict` with a valid image returns 200 and 5 predictions (the default), each with a name and a probability between 0 and 1, sorted from highest to lowest. |
| `test_top_k_parameter` | With `top_k=3` it returns exactly 3 predictions. |
| `test_check_image_format` | A file that is not an image (text) gives 400 with the message `Invalid image file`. |
| `test_check_corrupt_image` | A JPEG cut in half (correct header, incomplete data) gives 400 with `Invalid image file`. `Image.open` only reads the header and the error appears when decoding, which is why the endpoint calls `image.load()` inside the `try`. |
| `test_top_k_out_of_bounds` (0, 103) | A `top_k` outside the range 1–102 gives 422. |
| `test_file_not_provided` | A request with no file gives 422. |
| `test_startup_fails_when_checkpoint_missing` | With `CHECKPOINT_PATH` pointing to a file that does not exist, starting the application raises `FileNotFoundError`. |
| `test_startup_fails_when_model_cannot_be_loaded` | If the file exists but the loader fails, startup raises that error. |
| `test_predict_returns_503_when_model_missing` | If the model is removed from `app.state`, `POST /predict` gives 503. |
 
### `tests/test_model_store.py`: model download from S3 and hash check
 
Uses `FakeS3` in place of the boto3 client (by patching `model_store.boto3.client`), so no network or AWS credentials are involved. The first three tests call `download_checkpoint` directly; the last three run the application startup (`lifespan`) through `TestClient`, with the environment variables that configure the download.
 
| Test | What it checks |
| --- | --- |
| `test_download_with_correct_hash_succeeds` | With the SHA-256 of the fake content, the file is written to the destination and the fake client received exactly one call with the expected bucket, key and path. |
| `test_download_with_incorrect_hash_fails` | With a wrong hash, a `RuntimeError` whose message contains `Checksum mismatch` is raised, and the downloaded file does not remain at the destination. |
| `test_download_with_none_hash_succeeds` | With no hash (`None`), the check is skipped and the download succeeds. |
| `test_lifespan_downloads_checkpoint` | With `MODEL_S3_BUCKET` and `MODEL_S3_KEY` set, no hash and no file at `CHECKPOINT_PATH`, starting the application downloads the file to that path with the expected bucket and key. |
| `test_lifespan_fails_with_incorrect_hash` | With a wrong `MODEL_SHA256`, starting the application raises `Checksum mismatch` and no file remains at `CHECKPOINT_PATH`. |
| `test_lifespan_does_not_call_s3_without_env` | Without `MODEL_S3_BUCKET` and `MODEL_S3_KEY`, and with a local checkpoint in place, starting the application makes no call to S3 (the fake client records none). |
 
### `tests/test_gpu.py`: CUDA
 
The whole file is skipped automatically if no GPU is available (`pytest.mark.skipif`).
 
| Test | What it checks |
| --- | --- |
| `test_evaluate_gives_same_result_on_cpu_and_gpu` | `evaluate` gives the same result on CPU and GPU (within a tolerance, because floating point is not bit-identical across devices). |
| `test_train_one_epoch_runs_on_gpu` | After training one epoch on GPU, the model is still on the GPU and the metrics are valid. The `DataLoader` data is on CPU, so it also checks that `engine.py` moves it to the device. |
 
## Checking that the tests detect failures
 
A passing test does not prove it is useful: a test that can never fail protects nothing. To check this, the code was deliberately broken, the tests were run and the code was restored afterwards:
 
| Change | Tests that fail | What was observed |
| --- | --- | --- |
| Remove `optimizer.step()` from `train_one_epoch` | `test_train_one_epoch_updates_weights`, `test_model_can_overfit_toy_data` | In the second one, the final loss was identical to the initial one: the model did not move. |
| Remove `@torch.no_grad()` from `evaluate` | `test_evaluate_runs_without_autograd` | The spy recorded `[True, True, True, True]`: autograd was active in every call. |
| Remove `.convert("RGB")` from `predict_top_k` | `test_accepts_non_rgb_images` (`L` and `RGBA`) | Shape errors: 1 channel against 3 means for grayscale, and 4 against 3 with transparency. |
| Remove `ge=1` from the `top_k` parameter of `/predict` | `test_top_k_out_of_bounds[0]` | `assert 200 == 422`: without the lower bound, `top_k=0` was accepted. The `[103]` case kept passing, because `le=102` was still in place. |
| Change `except OSError` to `except UnidentifiedImageError` in `/predict` | `test_check_corrupt_image` | `OSError: Truncated File Read`: the truncated image is no longer caught and the error leaves the endpoint (`TestClient` re-raises it inside the test). `UnidentifiedImageError` inherits from `OSError`, but the failure when decoding a truncated image is a plain `OSError`. |
 
The same principle was applied to the CI security gates (Trivy and Checkov): they were shown to fail when they should, with test PRs that are not merged. See [security.md](./security.md#negative-tests-of-the-gates).
 
## What the tests do not cover
 
- **The real performance of the model.** It is measured by `evaluate.py` and `confusion_analysis.py` manually, and documented in `results.md`.
- **A real training run on the dataset.** `train.py` is tested with fake data and fake steps, not with Oxford 102 Flowers.
- **Scripts that depend on the dataset or on a checkpoint:** `evaluate.py`, `confusion_analysis.py`, `data_setup.py`, `explore_data.py` and the `main()` of `predict.py` (only `predict_top_k` is tested).
- **The GPU in continuous integration.** The CUDA tests only run on a machine with a GPU; in GitHub Actions they are skipped.
- **The API with the real model.** The API tests use a fake model: they check the contract (status codes, response format, input validation), not that the predictions are correct.
- **The real S3 and AWS.** The model-download tests use a fake client. They do not check that the real boto3 client behaves like the fake one, that the bucket and key exist, that credentials are found or that the IAM role has the right permissions. That was checked by hand in the AWS test (see [aws-manual-deployment.md](./aws-manual-deployment.md)). The tests also do not check the real model against its real hash.
- **The web page.** The JavaScript (`app.js`) has no automated tests; it was checked by hand in the browser.
- **The running container.** CI builds the image and scans it (Trivy), but does not start it. That the container starts, that `/health` answers and that the `HEALTHCHECK` marks it as `healthy` was checked by hand with `docker run` and `docker ps`.
## How imports are resolved
 
The tests import the project modules as an installed package: `from flower_classifier.model import SimpleCNN`, `from flower_classifier.model_transfer import ...`, `from flower_classifier.class_names import idx_to_name`.
 
This is the result of a change made after the tests were first written: the project was restructured as an installable Python package (`src/flower_classifier/`, with `pyproject.toml`), installed in editable mode:
 
```powershell
pip install -e ".[dev,api]"
```
 
The API and model-store tests import `app.main` and `app.model_store`, and `app/` is not an installed package (it lives at the project root). That is why `pyproject.toml` includes a `[tool.pytest.ini_options]` section with `pythonpath = ["."]`, which adds the project root to pytest's search path. Without it, a plain `pytest` would not find `app`.
 
## How to run the tests
 
From the project root, with the virtual environment activated:
 
```powershell
pytest -v
```
 
Expected result: 71 tests collected, in about a minute (56 seconds in the last run on the development machine, which has a GPU). On a machine with a GPU all 71 pass; without a GPU, 68 pass and 3 are skipped (the CUDA ones). To see why each one is skipped, `pytest -v -rs`. To run only the API tests: `pytest tests/test_api.py -v`; only the model-download tests: `pytest tests/test_model_store.py -v`. There is no need to download the dataset or train anything; only `test_model_transfer.py` needs internet the first time, to download the ImageNet weights.
 
## Continuous integration
 
The same tests run automatically in GitHub Actions (`.github/workflows/tests.yml`) on every `push` to `main` and on every Pull Request. The workflow installs the project (`pip install -e ".[dev,api]"`) on a clean Linux machine, with PyTorch for CPU only, and runs `pytest -v`. This detects problems that may go unnoticed in a local environment, such as a dependency missing from `pyproject.toml`. To speed up the runs, the download of the ImageNet weights needed by `test_model_transfer.py` is cached.
 
Since that machine has no GPU, the expected result there is **68 passed and 3 skipped**.
 
The tests workflow only receives read permissions on the repository (`permissions: contents: read`) and its actions are pinned by commit hash. The security checks do not live here: they are in another workflow, `security.yml` (Trivy on the image and Checkov on the `Dockerfile` and the workflows), which runs on the same events. See [security.md](./security.md).