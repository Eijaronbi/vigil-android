SHELL := /bin/bash
COMPOSE ?= docker compose -f export/docker-compose.yml

.PHONY: help up down logs ps seed test test-live lint fmt analyze apk apk-release e2e k8s k6

help:
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

up: ## Start Postgres, Redis and the API with Docker Compose
	$(COMPOSE) up -d --build
	@$(COMPOSE) ps

down: ## Stop the stack
	$(COMPOSE) down

logs: ## Tail API logs
	$(COMPOSE) logs -f api

ps: ## Show container status
	$(COMPOSE) ps

seed: ## Seed demo data
	$(COMPOSE) exec api python -m backend.scripts.seed_demo

test: ## Run the backend unit test suite
	cd .. && .venv/bin/python -m pytest tests -q

test-live: ## Run the live API suite against a running backend
	cd .. && VIGIL_E2E_BASE_URL=$${VIGIL_E2E_BASE_URL:-http://127.0.0.1:8000} .venv/bin/python -m pytest tests/test_e2e_live.py -v

lint: ## Python lint
	cd .. && .venv/bin/python -m ruff check backend tests

fmt: ## Format Python code
	cd .. && .venv/bin/python -m ruff format backend tests

analyze: ## Flutter static analysis
	cd ../vigil-app && flutter analyze

apk: ## Build the debug Android APK
	cd ../vigil-app && flutter build apk --debug

apk-release: ## Build the release Android APK
	cd ../vigil-app && flutter build apk --release --dart-define=VIGIL_API_BASE_URL=$${VIGIL_API_BASE_URL:-http://10.0.2.2:8000}

e2e: ## Run the Flutter test suite (live suites stay opt-in)
	cd ../vigil-app && flutter test

k8s: ## Apply the Kubernetes manifests
	kubectl apply -f export/k8s/

k6: ## Run the API load test
	k6 run export/loadtest/k6-api.js
