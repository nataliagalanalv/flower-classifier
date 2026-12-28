# Security

What security checks the project has, what each one is for, what they do **not** cover, and which risks are accepted on purpose. It describes a small personal project, not a formal audit or a regulatory compliance assessment.

The current figures (findings, passed checks, scan dates) are in the [README](../README.md#vulnerability-scanning). They are not repeated here so they cannot go out of date in two places at once.

## Summary of controls

| Control | What it checks | Where it runs | What enforces it |
| --- | --- | --- | --- |
| Image vulnerability scan | Known vulnerabilities (HIGH and CRITICAL) in the OS and Python packages of the built image | `security.yml`, job `trivy-image` | Trivy v0.76.1; the job fails with exit code 1 if there are findings (`--ignore-unfixed`, see [Accepted risks](#accepted-risks)) |
| Configuration scan | The `Dockerfile`, the workflow files and the Terraform code in `infra/` against Checkov's built-in rules | `security.yml`, job `checkov` (one step per target) | Checkov 3.4.0, image pinned by digest; the job fails if a rule fails. Inline skips are listed under [Infrastructure as code](#infrastructure-as-code-terraform) |
| Container hardening | Unprivileged user, no `pip` or `setuptools` in the final image, model kept out of the image, `HEALTHCHECK`, `.dockerignore` to keep the build context small (see [Build context leak](#build-context-leak)), targeted upgrade of the base-image packages that have a fix | `Dockerfile`, `.dockerignore` | The unprivileged user and the `HEALTHCHECK` are checked by Checkov; the rest is a design decision and shows up in the Trivy results |
| Workflow hardening | Token limited to `contents: read`; actions pinned by commit hash | `tests.yml`, `security.yml` | Permissions are checked by Checkov (`CKV2_GHA_1`); pinning by hash is done by hand |
| Model integrity | The model file is checked against a SHA-256 hash before it is loaded, and loaded with `weights_only=True` | `app/model_store.py`, `app/main.py` | The application itself (unit tests in `tests/test_model_store.py`); the server refuses to start on a mismatch |
| Branch protection | Nothing reaches `main` without a pull request and the four required CI checks passing; no force pushes, no branch deletion | GitHub ruleset `protect-main` on the default branch, with an empty bypass list | GitHub itself: a direct push is rejected, also for the repository owner (see [Negative tests](#negative-tests-of-the-gates)) |
| AWS base layer as code | Private encrypted versioned S3 bucket, ECR repository and the task and execution IAM roles, written in Terraform; formatting and validity checked | `infra/`; `terraform.yml` (`fmt -check`, `init -backend=false`, `validate`) and the Checkov step on `infra/` | Terraform tooling and Checkov. Applied once from a local machine and checked with a second `plan` ("No changes") and by reading the resources back, see [Infrastructure as code](#infrastructure-as-code-terraform) |
| AWS access control (manual proof of concept) | Private bucket, least-privilege IAM roles, one allowed IP address | The AWS account, see [AWS](#aws-manual-proof-of-concept) | AWS IAM and security groups; checked by hand in the console. The network part is not covered by any scanner yet |

The two security jobs and the Terraform check (`terraform.yml`) run on every pull request and on every push to `main`. The S3, ECR and IAM resources are now Terraform and are scanned by Checkov; the network and the ECS service of the manual test are not written as code yet, so no scanner sees them.

## Design principles

- **Make the build fail instead of only reporting.** A scanner that just prints a table ends up ignored.
- **Show that the gate can fail.** A green check says nothing until the same check has been seen red (see [Negative tests of the gates](#negative-tests-of-the-gates)).
- **Pin what runs in the pipeline.** Actions are pinned by commit hash, Trivy by version, Checkov and Terraform by image digest and the AWS provider by the committed lock file. A tag can be moved to point to different code; a commit hash or a digest cannot. This is not theoretical: the versions and tags of Trivy's own actions were affected by a supply-chain incident in March 2026 [link to the advisory: to be added once verified]. Pinning limits what can change under the pipeline without a review, but it does not make a pinned version safe by itself.
- **Least privilege.** The workflow token is read-only. On AWS, the application's role can read one file.
- **Read what was scanned, not just the colour of the check.** The log is part of the review.
- **Fix what has a fix; accept only what has none.** A finding with an available patch is not covered by an accepted risk (see [Accepted risks](#accepted-risks)).

## Negative tests of the gates

| Gate | Negative test | Result |
| --- | --- | --- |
| Trivy | [PR #9](https://github.com/nataliagalanalv/flower-classifier/pull/9) (closed, never merged) pinned the vulnerable Pillow 12.3.0 | `security` failed with exit code 1 and the Pillow findings; `tests` passed |
| Checkov | [PR #13](https://github.com/nataliagalanalv/flower-classifier/pull/13) (closed, never merged) removed the `HEALTHCHECK` | The Dockerfile step failed with `CKV_DOCKER_2`; `tests` and `trivy-image` passed |
| Branch protection | An empty commit pushed straight to `main` with `git push origin main` (2026-12-28, with the owner's account) | Rejected with `GH013`: "Changes must be made through a pull request" and "4 of 4 required status checks are expected" |

The screenshots are in `docs/images/`; for the protection of `main` they are [`main-protected-push-rejected.png`](images/main-protected-push-rejected.png), [`main-protected-ruleset.png`](images/main-protected-ruleset.png) and [`main-protected-pr-checks.png`](images/main-protected-pr-checks.png) (a pull request with the four required checks passed). Two of these tests did not work the first time, and both taught something:

- **The first Trivy test was not valid.** It used `pillow>=12.3.0`, which still resolves to Pillow 13.0.0, so nothing vulnerable was installed and the check stayed green. A negative test has to really create the condition it claims to test, so it was changed to `pillow==12.3.0`.
- **The first Checkov job only scanned half of its targets.** It passed `--file` and `--directory` in one command, and the log had a `github_actions scan results` block but no `dockerfile scan results` block. The Dockerfile was never checked, so removing the `HEALTHCHECK` stayed green. It was fixed in [PR #14](https://github.com/nataliagalanalv/flower-classifier/pull/14) with one step per target. The cause of the single command behaving that way is not known; the log is the only evidence.

The model-integrity control has its own negative tests in `tests/test_model_store.py`: a wrong hash raises an error and removes the downloaded file, and the server refuses to start in that case.

**Not yet done:** the two checks added with Terraform (`terraform fmt -check` and the Checkov step on `infra/`) have not been seen failing on purpose. There is some indirect evidence for Checkov: its first run on `infra/` reported six failed checks, and each was either fixed in the code or skipped with a written reason. A deliberate failing pull request for each of them is still pending.

## Infrastructure as code (Terraform)

The base layer of the AWS test is written in Terraform in `infra/`: the model bucket, the ECR repository, the task role (it can read one S3 object) and the execution role. It was applied once from a local machine. The state is a local file that is never committed (see `.gitignore` and `.dockerignore`, and [Build context leak](#build-context-leak) for why the second one matters).

| Control | What it does | How it was checked |
| --- | --- | --- |
| Pinned versions | Terraform `>= 1.17` (tested with 1.17.3), AWS provider `~> 6.0`; the lock file pins the exact provider version (6.74.0) and is committed | `terraform init` reads the lock file; CI runs `init` and `validate` |
| Private model bucket | All public access blocked, SSE-S3 (AES256), versioning on, `force_destroy` off, lifecycle rules (noncurrent versions expire after 90 days, incomplete multipart uploads are aborted after 7) | Checkov, `plan`, settings read back after `apply` |
| ECR repository | Immutable tags, scan on push, AES256 encryption | Checkov, `plan` |
| Least-privilege roles | The task role policy allows `s3:GetObject` on one object ARN, built by reference to the bucket resource. Trust policies are limited with `aws:SourceAccount` and `aws:SourceArn` | Policy documents in `plan`; the SHA-256 of the model in the bucket was compared with the local file after re-uploading it |
| Default tags | `Project` and `ManagedBy` on every resource | `plan` |
| Idempotence | A second `plan` after `apply` shows "No changes" | Command output |

Checkov result on `infra/`: 52 passed, 0 failed, 5 skipped. The first run reported six failed checks; each was either fixed in the code or skipped with a reason. The skips are inline `#checkov:skip` comments next to each resource, so the reason travels with the code:

| Check | What the rule asks for | Why it is skipped |
| --- | --- | --- |
| `CKV_AWS_145` | Bucket encrypted with a customer-managed KMS key | SSE-S3 (AES-256) is enough for now; a customer-managed KMS key adds cost and key-policy maintenance |
| `CKV_AWS_18` | Access logging on the bucket | One non-personal artifact read once at startup; a log bucket adds cost. To be revisited with monitoring |
| `CKV_AWS_144` | Cross-region replication | A local backup of the model exists; replication adds a second bucket and cost |
| `CKV2_AWS_62` | Event notifications on the bucket | Nothing consumes the events |
| `CKV_AWS_136` | ECR repository encrypted with a customer-managed KMS key | AES-256 is enough for now; a customer-managed KMS key adds cost and key-policy maintenance |

A skip is a decision, like an accepted risk: it stays until the reason stops being true (for example, if the bucket ever holds anything sensitive).

CI runs `terraform fmt -check`, `init -backend=false` and `validate` (workflow `terraform.yml`) with the official Terraform image pinned by digest. It has no AWS credentials and does not run `plan`; that needs OIDC (see [Next steps](#next-steps)). The plan output contains the AWS account ID, so it is not published.

## AWS (manual proof of concept)

The application was deployed once, by hand, on ECS Fargate. The full description, with evidence and lessons, is in [`aws_manual_deployment.md`](./aws_manual_deployment.md). The bucket, the ECR repository and the roles of this test were later deleted, after checking that the SHA-256 of the model matched, and recreated from Terraform (see above). The security-relevant parts:

| Control | What it does | How it was checked |
| --- | --- | --- |
| Private model bucket | All public access blocked, SSE-S3 encryption, versioning on, in a EU region (`eu-south-2`) | Settings read in the console |
| Least-privilege task role | `s3:GetObject` on one object ARN. No listing, no writes, no other resources | The policy JSON in the console; the app loaded the model with it |
| Two separate roles | Execution role (pulls the image, sends logs) and task role (used by the app code). Trust policy of the task role limited with `aws:SourceAccount` and `aws:SourceArn` against the confused deputy problem | Reviewed in the console; checked against the AWS documentation while designing it |
| No credentials in the image or in the task definition | The app gets temporary credentials from the task role | The model loaded in ECS without any keys configured |
| Model integrity | SHA-256 check and `weights_only=True`, see [Summary of controls](#summary-of-controls) | Unit tests; real end-to-end run |
| Network exposure | A security group allowing TCP 8000 from one IPv4 address (`/32`) and nothing else | A request from the allowed address worked. A request from another network was **not** tested. A task launched with the wrong security group was unreachable (see the lessons in the AWS document) |
| Short log retention | Log group with 1 week retention, because the logs contain client IP addresses | Settings read in the console |
| Immutable image tags | ECR does not allow overwriting a tag | Setting read in the console |

A side effect worth knowing: because the task role cannot list the bucket, S3 will normally answer "access denied" instead of "not found" when the key is wrong. This is S3's behaviour as I understand it; it was not tested here.

Local access to AWS uses an IAM user signed in with `aws login`. Always check that the identity is the IAM user and not the root user before running commands.

## Accepted risks

| Risk | Why it is accepted | Review |
| --- | --- | --- |
| HIGH findings in Debian packages of the base image with no fixed version available | Nothing can be fixed in this repository until Debian publishes a fix. CI hides them with `--ignore-unfixed`; the local command in the README does not use it, so they stay visible. It has **not** been assessed whether each one is reachable from this application | Scan again every time the base image is rebuilt and when the base image tag moves to a newer version |
| Manual AWS test: default VPC, public IP on the task, HTTP only, access from a single home IP address | It was a short test, destroyed the same evening. Nothing like it should stay running | Replaced by Terraform with its own VPC, a load balancer and TLS (see [Next steps](#next-steps)) |
| Logs without a customer-managed KMS key | The logs hold request lines and client IP addresses, kept for 1 week, and nothing else sensitive was noticed. A customer-managed key adds cost and a key policy to maintain | Revisit if the logs start to hold anything more sensitive |
| The execution role uses the AWS managed policy `AmazonECSTaskExecutionRolePolicy` | It is the standard policy for that role and has no access to the model or to user data | The role is now written in Terraform with this managed policy attached by ARN; review its permissions when the ECS service is written as code |
| Five Checkov checks skipped on the Terraform code | Each has a written reason next to the resource; see [Infrastructure as code](#infrastructure-as-code-terraform) | Revisit if the bucket ever holds anything sensitive, when monitoring is added, or if a second region or a log bucket is added |

An accepted risk is a decision, not a fix: it stays on this list until the findings disappear or are assessed one by one.

**What an accepted risk does not cover.** A finding that has a fixed version available is not covered by the first row. This has happened three times: Trivy failed in CI on a HIGH finding in `zlib1g` (2026-11-12), then (2026-11-30) in `libzstd1`, and most recently (2026-12-04) in OpenSSL (`libssl3t64`, `openssl`, `openssl-provider-legacy`). Each time Debian had already published a fixed version that the base image tag had not yet picked up. The two OpenSSL vulnerabilities had first been counted among the findings with no fix, and later got one. That is why a status such as `fix_deferred` (the one `perl-base` has today) is not permanent. The fix was a targeted `apt-get install --only-upgrade zlib1g libzstd1 libssl3t64 openssl openssl-provider-legacy` step in the `Dockerfile`, which changes only the named packages and is easy to review. A blanket `apt-get upgrade` would change an unpredictable set of packages on every build. The extra packages in that line become redundant once the base image ships the fixed versions; the list should be reviewed, and shortened, when the base image tag moves.

## Build context leak

**What happened.** After the Terraform code was added in `infra/`, a local build of the image sent 828.89 MB of build context instead of the usual 66 KB or so, and the image contained `/app/infra/terraform.tfstate`, its backup and the AWS provider binary. `.dockerignore` is an exclusion list and `infra/` was not on it, so `COPY . .` copied it. `.gitignore` does not help here: Docker copies what is on disk, not what Git tracks.

**How it was found.** Not by a gate: nothing failed because of it. Two details in the local output looked wrong: the size of the build context in the build log, and a `gobinary` row in the Trivy report for `app/infra/.terraform/providers/.../terraform-provider-aws_v6.74.0_x5.exe`. A `find` inside the image confirmed the state files. It is the "read what was scanned" principle again.

**Impact.** Only images built on that machine were affected. CI builds from a clean checkout, where the state file does not exist (it is gitignored and was never committed), and the ECR repository is still empty, so no image with that content was pushed. A state file can hold sensitive values and identifiers such as the AWS account ID, so it must never end up in an image that is shared.

**Fix.** `infra`, `**/.terraform`, `**/*.tfstate`, `**/*.tfstate.*`, `**/*.tfplan` and `**/tfplan` were added to `.dockerignore`. Then the exported image file and the images were deleted, the builder cache was pruned, the image was rebuilt with `--no-cache` and the same `find` came back empty.

**What is still open.** An exclusion list has to be updated every time a new folder appears, and it failed the first time that happened. An allowlist (ignore everything, then re-include only `app/`, `src/` and `pyproject.toml`) fails safe. It is listed under [Known gaps](#known-gaps).

## Known gaps

Not done yet, in no particular order:

- **No scheduled scan.** Scans run on push and on pull request. The vulnerability database is updated daily, so a new CVE affecting an unchanged image is not detected until the next change. The `zlib1g`, `libzstd1` and OpenSSL cases above were found this way.
- **No second reviewer.** The ruleset requires a pull request but 0 approvals, because the repository has a single maintainer; nobody else reviews a change before it is merged. The required checks are the only gate, and the bypass list is empty, so the rule also applies to the owner. If a collaborator joins, require at least one approval.
- **New checks are not required automatically.** `main` is protected since 2026-12-28 (pull request and four required checks, see [Negative tests](#negative-tests-of-the-gates)). Before that, a direct push to `main` was possible and had happened with documentation commits. A check added later (for example secret scanning) only blocks merging once it is added to the ruleset by hand.
- **Dependencies are declared with `>=`.** Two builds on different days may install different versions. Pinning the versions or using a lock file is missing.
- **The base image is referenced by tag** (`python:3.14-slim`), not by digest. The tag keeps receiving rebuilds with security patches, which is useful, but builds are not reproducible.
- **`runs-on: ubuntu-latest` is not pinned**, so the runner image changes over time. Some actions are on old versions (the checkout step shows a Node 20 deprecation warning); upgrading them requires reading each version's release notes first.
- **No secret scanning in CI.** Trivy's secret scanner is disabled (`--scanners vuln`) because it timed out on the 2 GB image. Scanning the repository files instead of the image layers fits better and is still to be evaluated.
- **The application code is not analysed** (neither static nor dynamic analysis).
- **The API has no authentication and no rate limiting**, and the upload size limit has not been verified. `app/main.py` has to be reviewed before claiming anything about this.
- **The container is built and scanned in CI but never started there.** That it starts and becomes `healthy` was checked by hand with `docker run` and `docker ps`.
- **`.dockerignore` is an exclusion list.** A new folder is copied into the image until someone remembers to add it (see [Build context leak](#build-context-leak)). An allowlist would fail safe. No CI step checks what ends up in the image.
- **Only part of the AWS setup is code.** The bucket, the ECR repository and the IAM roles are Terraform and checked by Checkov. The network, the ECS service and the log group of the manual test are not written as code yet, so no tool checks them.
- **Terraform state is a local file.** One copy on one machine, no locking and no history. Remote state in S3 with locking is planned. The state is backed up by hand outside the repository.
- **No `terraform plan` in CI.** It needs AWS credentials in the pipeline, which should come through OIDC and not from stored keys.
- **The extra trust-policy conditions on the execution role are untested with ECS.** `aws:SourceAccount` and `aws:SourceArn` were added to it like on the task role. No task has run with this role yet; if a task cannot start or pull its image, they are the first thing to check.
- **The scanners are not on their latest versions.** The last Trivy run announced 0.77.0 (the pinned one is 0.76.1), and Checkov is pinned at 3.4.0. Upgrading means reading the release notes first.
- **IAM is not restricted to the region in use.** A condition on `aws:RequestedRegion` would limit mistakes and misuse to one region.
- **Local sign-in is an IAM user with `aws login`.** IAM Identity Center would be stricter and is a candidate.
- **No monitoring or alarms yet.** Planned for the CloudWatch stage.
- **The console's defaults created things that were not asked for** (a pre-selected `default` security group and an auto-created log group without retention), as described in the AWS document. The only reliable defence is to write infrastructure as code and review what exists.

## What scanners cannot tell you

- **Trivy** reports *known* vulnerabilities in installed packages. It does not find unknown ones, and a clean scan is a statement about its database on that day.
- **Checkov** applies the rules it ships with. For example, no rule about pinning actions by hash appeared in its output, so no tool verifies that control here.
- **`terraform validate`** checks syntax and internal consistency, not whether the plan does what you meant; `plan` has to be read.
- **Neither Trivy nor Checkov checks regulatory compliance**, GDPR included.

## Privacy (GDPR): partly answered, not yet written up

No scanner checks this and it is not written up yet. Some of the questions can now be answered from the code and from the AWS test; the rest are still open. This is engineering documentation, not legal advice.

**What is known:**

- **Uploaded images are not stored.** The `/predict` handler reads the upload into memory, decodes it and returns the predictions; no code in the handler writes the file anywhere. The rest of the prediction path (`predict_top_k`) has not been audited for side effects.
- **Client IP addresses are logged.** Uvicorn's access log line includes the client IP address, and in AWS the logs go to CloudWatch Logs in `eu-south-2` (Spain), with 1 week retention in the manual test. An IP address is personal data under the GDPR.

**Still open:**

- Can uploads carry personal data (for example, GPS coordinates in the EXIF metadata)? The handler does not use that metadata, but `predict_top_k` and the logs have not been checked for it.
- Is anything collected beyond what the prediction needs (data minimisation)? Should the access log keep the full client IP?
- Where will the logs and stored data live in the final deployment, and for how long?
- What the application tells users about all of this (a privacy notice).

The write-up is planned for the last weeks of the project.

## Next steps

Planned, in order of priority:

1. Add a scheduled run of the security workflow.
2. Pin the dependency versions, decide how to pin the base image and move `.dockerignore` to an allowlist.
3. Add a smoke test to CI that starts the container and waits for it to be `healthy`.
4. Finish the Terraform: variables and outputs, remote state in S3 with locking, its own VPC instead of the default one with the security group declared explicitly, a log group with retention and the ECS Fargate service (a load balancer with TLS is optional). Run Checkov on all of it, and add failing pull requests for `fmt` and for the Checkov step on `infra/`.
5. GitHub Actions authenticating to AWS through OIDC instead of long-lived keys, pushing images tagged with the commit hash, with `plan` on pull requests.
6. CloudWatch monitoring and alarms; restrict IAM to the region in use.
7. Write up the privacy section above.

All AWS items are plans; each one has to be checked against the current AWS documentation when it is implemented.