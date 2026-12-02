# Provides common commands for developing and validating the project.
.DEFAULT_GOAL := help

# Matches GitHub's Linux runners, including when act runs on Apple Silicon.
ACT_FLAGS ?= --workflows .github/workflows/ci.yml --container-architecture linux/amd64 --platform ubuntu-latest=catthehacker/ubuntu:act-latest
# Binds the checkout so the secrets job's nested Docker scan can read it on the host.
ACT_SECURITY_FLAGS ?= --workflows .github/workflows/security.yml --container-architecture linux/amd64 --platform ubuntu-latest=catthehacker/ubuntu:act-latest --bind
# Keeps local application configuration and credentials out of simulated CI jobs.
ACT_INPUTS := --env-file /dev/null --secret-file /dev/null --var-file /dev/null --input-file /dev/null

.PHONY: act-list act-check act-docker act-secrets act-ci migrate migration-check help install run dev check lint format-check typecheck format test test-failed build docker-build docker-start docker-start-production docker-down-production docker-logs-production docker-up docker-down docker-logs
.PHONY: version-major version-minor version-patch
.PHONY: migrate-dev migrate-production
.PHONY: docker-push

# Names development images with the project, normalized branch, and latest tag.
docker-build docker-start docker-up docker-push: export YOINK_IMAGE = $(shell python3 -c 'import re, subprocess, tomllib; project = tomllib.load(open("pyproject.toml", "rb"))["project"]; branch = subprocess.check_output(["git", "branch", "--show-current"], text=True).strip() or subprocess.check_output(["git", "rev-parse", "--short=12", "HEAD"], text=True).strip(); print(project["name"] + "-" + (re.sub(r"[^a-z0-9]+", "-", branch.lower()).strip("-") or "detached") + ":latest")')

# Preserves version-and-commit image names for production builds.
docker-start-production: export YOINK_IMAGE = yoink-backend:$(shell python3 -c 'import tomllib; print(tomllib.load(open("pyproject.toml", "rb"))["project"]["version"])')-$(shell git rev-parse --short=12 HEAD)

help:
	@printf '%s\n' \
	  'act-list      List GitHub Actions jobs available locally' \
	  'act-check     Run lint, types, tests, and packaging with act' \
	  'act-docker    Run the Docker build and smoke test with act' \
	  'act-secrets   Run the GitHub secrets workflow locally with act' \
	  'act-ci        Run the full GitHub Actions workflow with act' \
	  'install       Install locked development dependencies' \
	  'migrate       Apply migrations to the APP_ENV-selected database' \
	  'migrate-dev   Apply migrations to the development database' \
	  'migrate-production Apply migrations to the production database' \
	  'migration-check Check ORM models against the migrated schema' \
	  'run           Start the API on port 8000' \
	  'dev           Start the API with automatic reload' \
	  'check         Run lint, formatting, types, and tests' \
	  'lint          Run Ruff lint checks' \
	  'format-check  Check formatting without modifying files' \
	  'typecheck     Run strict mypy checks' \
	  'format        Apply lint fixes and formatting' \
	  'test          Run tests with coverage' \
	  'test-failed   Rerun last failed tests with detailed failure output' \
	  'build         Build wheel and source distribution' \
	  'version-major Bump the major version and reset minor and patch' \
	  'version-minor Bump the minor version and reset patch' \
	  'version-patch Bump the patch version' \
	  'docker-build  Build the Docker image' \
	  'docker-push   Upload the development image using ECR_REPOSITORY_URI in .env.local' \
	  'docker-start  Build, migrate, and start the API in Docker' \
	  'docker-start-production Build, migrate, and start using Amazon RDS' \
	  'docker-down-production Stop the production API' \
	  'docker-logs-production Follow production API logs' \
	  'docker-up     Alias for docker-start' \
	  'docker-down   Stop and remove Docker services' \
	  'docker-logs   Follow backend container logs'

install:
	uv sync --locked

run:
	uv run --locked yoink-backend

dev:
	uv run --locked uvicorn yoink_backend.app:app --reload --no-access-log --host 127.0.0.1 --port 8000

check: lint format-check typecheck test

lint:
	uv run --locked ruff check .

format-check:
	uv run --locked ruff format --check .

typecheck:
	uv run --locked mypy

format:
	uv run --locked ruff check --fix .
	uv run --locked ruff format .

test:
	uv run --locked pytest

# Reruns cached failures with full tracebacks and locals, skipping coverage requirements.
test-failed:
	uv run --locked pytest --lf --last-failed-no-failures=none -vv --tb=long --showlocals --no-cov

build:
	uv build

# Bumps the major version and synchronizes the lockfile and installed package.
version-major:
	uv version --bump major

# Bumps the minor version and synchronizes the lockfile and installed package.
version-minor:
	uv version --bump minor

# Bumps the patch version and synchronizes the lockfile and installed package.
version-patch:
	uv version --bump patch

docker-build:
	docker compose --env-file .env.local build

# Authenticates to ECR and uploads the existing development image with only the latest tag.
docker-push:
	@set -eu; \
	repository=$$(uv run --locked python -c 'from dotenv import dotenv_values; print(dotenv_values(".env.local").get("ECR_REPOSITORY_URI") or "")'); \
	test -n "$$repository" || { echo 'Set ECR_REPOSITORY_URI in .env.local to the ECR repository URI without a tag.' >&2; exit 1; }; \
	docker image inspect "$(YOINK_IMAGE)" > /dev/null; \
	registry=$${repository%%/*}; \
	password=$$(aws ecr get-login-password); \
	printf '%s' "$$password" | docker login --username AWS --password-stdin "$$registry"; \
	docker tag "$(YOINK_IMAGE)" "$$repository:latest"; \
	docker push "$$repository:latest"

# Builds the API, prepares its database, and waits until the service is healthy.
docker-start:
	docker compose --env-file .env.local build backend migrate
	docker compose --env-file .env.local up --detach --wait postgres
	docker compose --env-file .env.local run --rm --no-deps migrate
	docker compose --env-file .env.local up --detach --wait backend

# Starts only the API and applies migrations to the configured RDS database.
docker-start-production:
	docker compose --env-file .env.local -f compose.production.yaml build backend migrate
	docker compose --env-file .env.local -f compose.production.yaml run --rm --no-deps migrate
	docker compose --env-file .env.local -f compose.production.yaml up --detach --wait backend

# Stops the production API without changing the RDS database.
docker-down-production:
	docker compose --env-file .env.local -f compose.production.yaml down

# Follows logs from the production API connected to RDS.
docker-logs-production:
	docker compose --env-file .env.local -f compose.production.yaml logs --follow backend

# Preserves the existing startup command with the same migration ordering.
docker-up: docker-start

docker-down:
	docker compose --env-file .env.local down

docker-logs:
	docker compose --env-file .env.local logs --follow backend

migrate:
	uv run --locked alembic upgrade head

# Applies pending migrations explicitly to the development database.
migrate-dev:
	APP_ENV=development uv run --locked alembic upgrade head

# Applies pending migrations explicitly to the production database.
migrate-production:
	APP_ENV=production uv run --locked alembic upgrade head

migration-check:
	uv run --locked alembic check

# Lists jobs without starting runner containers.
act-list:
	act push $(ACT_FLAGS) $(ACT_INPUTS) --list

# Runs the Python CI jobs in sequence and stops on the first failure.
act-check:
	act push $(ACT_FLAGS) $(ACT_INPUTS) --job lint
	act push $(ACT_FLAGS) $(ACT_INPUTS) --job checks
	act push $(ACT_FLAGS) $(ACT_INPUTS) --job build

# Exercises the workflow's Docker build and startup smoke test.
act-docker:
	act push $(ACT_FLAGS) $(ACT_INPUTS) --job docker

# Runs every push-triggered job from the backend workflow.
act-ci:
	act push $(ACT_FLAGS) $(ACT_INPUTS)

# Runs only the secrets job, using its checked-in Betterleaks configuration.
act-secrets:
	act push $(ACT_SECURITY_FLAGS) $(ACT_INPUTS) --job secrets
