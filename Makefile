# Go tourne dans un conteneur (scripts/go.sh) : aucune installation de Go requise sur l'hôte.
GO := ./scripts/go.sh
TEST_DB ?= postgres://hongandi:hongandi@127.0.0.1:5433/postgres?sslmode=disable

.PHONY: build test test-unit vet db up

build:
	$(GO) build -o bin/hongandi ./cmd/hongandi

test:
	HONGANDI_TEST_DATABASE_URL="$(TEST_DB)" $(GO) test -race -count=1 ./...

test-unit:
	$(GO) test -count=1 ./...

vet:
	$(GO) vet ./...

db:
	docker compose up -d db

up:
	docker compose up -d --build
