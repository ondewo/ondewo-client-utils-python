# Makefile for ondewo-client-utils-python
#
# Documentation conventions used in this file:
#   - Any target with a trailing `## <text>` comment is listed by `make help`.
#   - Section banners (`####...`) are listed by `make makefile_chapters`.
#
# Common developer targets:
#   make setup_developer_environment_locally  Install uv, sync deps into .venv, install pre-commit hooks
#   make ruff / make mypy                      Run the linters via the uv-managed environment
#   make test                                  Run the unit tests + 100% coverage gate
#   make release                               Run the full automated release (branch, tag, GitHub, PyPI)

export

# PR BEFORE RELEASE
# 1 - Update Version Number
# 2 - Update RELEASE.md
# 3 - make update_setup
#
# Fully automated build and deploy process for ondewo-client-utils-python
# Release Process Steps:
# 1 - Create Release Branch and push
# 2 - Create Release Tag and push
# 3 - GitHub Release
# 4 - PyPI Release

# MUST BE THE SAME AS API in Mayor and Minor Version Number
# example: API 2.9.0 --> Client 2.9.X
ONDEWO_PACKAGE_VERSION=$(shell sed -nE 's/^__version__[^=]*= *"([^"]+)".*/\1/p' ondewo/version.py)


PYPI_USERNAME?=ENTER_HERE_YOUR_PYPI_USERNAME
PYPI_PASSWORD?=ENTER_HERE_YOUR_PYPI_PASSWORD

# You need to setup an access token at https://github.com/settings/tokens - permissions are important
GITHUB_GH_TOKEN?=ENTER_YOUR_TOKEN_HERE

# Terminate on the ***** separator that delimits release entries, NOT on /\*\*/ — that matched the first
# markdown **bold** span (or `**kwargs`) inside the entry and silently truncated the notes there, with no error from
# `gh release create` (4.1.0 lost its last bug fix). Same fix as ondewo-nlu-client-python's Makefile.
CURRENT_RELEASE_NOTES=`cat RELEASE.md \
	| perl -ne 'print if /Release ONDEWO CLIENT UTILS PYTHON ${ONDEWO_PACKAGE_VERSION}/../^\*{5}/'`


# Choose repo to release to - Example: "https://github.com/ondewo/ondewo-nlu-client-python"
GH_REPO="https://github.com/ondewo/ondewo-client-utils-python"

# Utils release docker image environment variables
IMAGE_UTILS_NAME=ondewo-client-utils-python:${ONDEWO_PACKAGE_VERSION}

DEVOPS_ACCOUNT_GIT="ondewo-devops-accounts"
DEVOPS_ACCOUNT_DIR="./${DEVOPS_ACCOUNT_GIT}"

.PHONY: security_audit

.DEFAULT_GOAL := help

########################################################
#       ONDEWO Standard Make Targets
########################################################

setup_developer_environment_locally: install_uv install_dependencies_locally install_precommit_hooks ## Ready a fresh laptop: install uv, sync runtime+dev deps into .venv, install pre-commit hooks

install_uv: ## Install the uv package manager if it is not already available
	@command -v uv >/dev/null 2>&1 || curl -LsSf https://astral.sh/uv/install.sh | sh

install_precommit_hooks: ## Installs pre-commit hooks and sets them up for the ondewo-client-utils-python repo
	uv run pre-commit install
	uv run pre-commit install --hook-type commit-msg

precommit_hooks_run_all_files: ## Runs all pre-commit hooks on all files and not just the changed ones
	uv run pre-commit run --all-files

install_dependencies_locally: ## Install runtime + dev dependencies locally into the uv-managed .venv
	uv sync --extra dev

ruff: ## Lint with ruff (replaces flake8)
	uv run ruff check .

ruff_fix: ## Lint with ruff and auto-fix fixable issues
	uv run ruff check --fix .

ruff_format: ## Format the codebase with ruff (replaces autopep8)
	uv run ruff format .

mypy: ## Run mypy static code checking
	uv run mypy ondewo tests

cythonize: ## Compile the pure-Python ondewo modules into native extensions (skips dataclasses)
	uv run python cython_compile.py build_ext --inplace

help: ## Print usage info about help targets
	# (first comment after target starting with double hashes ##)
	@grep -E '^[a-zA-Z0-9_-]+:.*?## .*$$' Makefile | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-30s\033[0m %s\n", $$1, $$2}'

makefile_chapters: ## Shows all sections of Makefile
	@echo `cat Makefile| grep "########################################################" -A 1 | grep -v "########################################################"`

########################################################
#       Test
########################################################

test: ## Run the unit tests + 100% coverage gate (config in pytest.ini / .coveragerc)
	uv run pytest

security_audit: ## Audit the locked dependency set (all extras) for known CVEs with pip-audit (blocking)
	uv export --frozen --all-extras --no-emit-project --no-hashes > $${TMPDIR:-/tmp}/ondewo-client-utils-audit.txt
	uvx pip-audit -r $${TMPDIR:-/tmp}/ondewo-client-utils-audit.txt --no-deps --disable-pip

########################################################
#       Release
########################################################

# BEFORE "release"
# update_setup: ## Update version in setup.py
#	@sed -i "s/version='[0-9]*.[0-9]*.[0-9]*'/version='${ONDEWO_PACKAGE_VERSION}'/g" setup.py

release: create_release_branch create_release_tag build_and_release_to_github_via_docker build_and_push_to_pypi_via_docker ## Automate the entire release process
	@echo "Release Finished"

create_release_branch: ## Create Release Branch and push it to origin
	git checkout -b "release/${ONDEWO_PACKAGE_VERSION}"
	git push -u origin "release/${ONDEWO_PACKAGE_VERSION}"

create_release_tag: ## Create Release Tag and push it to origin
	git tag -a ${ONDEWO_PACKAGE_VERSION} -m "release/${ONDEWO_PACKAGE_VERSION}"
	git push origin ${ONDEWO_PACKAGE_VERSION}

build_and_push_to_pypi_via_docker: push_to_pypi_via_docker_image  ## Release automation for building and pushing to pypi via a docker image

build_and_release_to_github_via_docker: build_utils_docker_image release_to_github_via_docker_image  ## Release automation for building and releasing on GitHub via a docker image

# "$${GITHUB_GH_TOKEN}" is expanded by the shell from the environment. $(GITHUB_GH_TOKEN) would be
# expanded by make INTO the recipe line, i.e. onto the argv of `/bin/sh -c`.
login_to_gh: ## Login to Github CLI with Access Token
	@printf '%s\n' "$${GITHUB_GH_TOKEN}" | gh auth login -p ssh --with-token

build_gh_release: ## Generate Github Release with CLI
	gh release create --repo $(GH_REPO) "$(ONDEWO_PACKAGE_VERSION)" -n "$(CURRENT_RELEASE_NOTES)" -t "Release ${ONDEWO_PACKAGE_VERSION}"

install:  ## Install requirements
	uv sync

build_utils_docker_image:  ## Build utils docker image
	docker build -f Dockerfile.utils -t ${IMAGE_UTILS_NAME} .

push_to_pypi_via_docker_image:  ## Push source code to pypi via docker
	[ -d $(OUTPUT_DIR) ] || mkdir -p $(OUTPUT_DIR)
	@docker run --rm \
		-v ${shell pwd}/dist:/home/ondewo/dist \
		-e PYPI_USERNAME \
		-e PYPI_PASSWORD \
		${IMAGE_UTILS_NAME} make push_to_pypi
	rm -rf dist

show_pypi: build_package ## Build the package and print the contents of the resulting sdist
	tar xvfz dist/ondewo_client_utils-${ONDEWO_PACKAGE_VERSION}.tar.gz
	tree ondewo_client_utils-${ONDEWO_PACKAGE_VERSION}

show_pypi_via_docker_image: build_utils_docker_image ## Show the contents of the pypi package via docker
	[ -d $(OUTPUT_DIR) ] || mkdir -p $(OUTPUT_DIR)
	@docker run --rm \
		-v ${shell pwd}/dist:/home/ondewo/dist \
		-e PYPI_USERNAME \
		-e PYPI_PASSWORD \
		${IMAGE_UTILS_NAME} make show_pypi
	rm -rf dist


push_to_pypi: build_package upload_package clear_package_data ## Build, upload to PyPI and clean up (run inside the release docker image)
	@echo 'YAY - Pushed to pypi : )'

push_to_gh: login_to_gh build_gh_release ## Log in to GitHub and create the GitHub release (run inside the release docker image)
	@echo 'Released to Github'

release_to_github_via_docker_image:  ## Release to Github via docker
	@docker run --rm \
		-e GITHUB_GH_TOKEN \
		${IMAGE_UTILS_NAME} make push_to_gh

build_package: ## Build the sdist and wheel into dist/
	uv build
	chmod a+rw dist -R

# Credentials reach twine and docker through the environment (the global `export` above), never as
# argv values: /proc/<pid>/cmdline is world-readable, so `-p<password>` or `-e VAR=<value>` would show
# them to every user on the host.
upload_package: ## Upload the built dist/* artifacts to PyPI with twine
	@TWINE_USERNAME="$${PYPI_USERNAME}" TWINE_PASSWORD="$${PYPI_PASSWORD}" twine upload --verbose -r pypi dist/*

clear_package_data: ## Remove build artifacts (build/, dist/, *.egg-info)
	rm -rf build dist/* ondewo_client_utils.egg-info

ondewo_release: spc clone_devops_accounts run_release_with_devops ## Release with credentials from devops-accounts repo
	@rm -rf ${DEVOPS_ACCOUNT_GIT}

clone_devops_accounts: ## Clones devops-accounts repo
	if [ -d $(DEVOPS_ACCOUNT_GIT) ]; then rm -Rf $(DEVOPS_ACCOUNT_GIT); fi
	git clone git@ssh.bitbucket.org:ondewo/${DEVOPS_ACCOUNT_GIT}.git

# The credentials are exported into the sub-make's ENVIRONMENT. `make release NAME=<value>` would put
# every value on make's argv, which /proc/<pid>/cmdline shows to every user on the host.
run_release_with_devops: ## Load credentials from the devops-accounts repo and run the full release
	@set -a \
		&& eval "$$(grep -h -E '^(GITHUB_GH_TOKEN|PYPI_USERNAME|PYPI_PASSWORD)=' \
			${DEVOPS_ACCOUNT_DIR}/account_github.env ${DEVOPS_ACCOUNT_DIR}/account_pypi.env)" \
		&& set +a \
		&& $(MAKE) release

spc: ## Checks if the Release Branch and Tag already exist
	$(eval filtered_branches:= $(shell git branch --all --list "release/${ONDEWO_PACKAGE_VERSION}" "origin/release/${ONDEWO_PACKAGE_VERSION}"))
	$(eval filtered_tags:= $(shell git tag --list "${ONDEWO_PACKAGE_VERSION}"))
# Local refs can be stale, so origin is asked too (exact ref names, no pattern matching).
	$(eval remote_refs:= $(shell git ls-remote origin "refs/heads/release/${ONDEWO_PACKAGE_VERSION}" "refs/tags/${ONDEWO_PACKAGE_VERSION}"))
	@if test "$(filtered_branches)" != ""; then echo "-- Test 1: Branch exists!!" && exit 1; else echo "-- Test 1: Branch is fine";fi
	@if test "$(filtered_tags)" != ""; then echo "-- Test 2: Tag exists!!" && exit 1; else echo "-- Test 2: Tag is fine";fi
	@if test "$(remote_refs)" != ""; then echo "-- Test 3: Branch or Tag exists on origin!!" && exit 1; else echo "-- Test 3: origin is fine";fi
