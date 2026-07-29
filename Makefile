JQ ?= jq
PYTHON ?= python3
PORT ?= 8080

.PHONY: run model test http-test ui-audit check container-test

run:
	PORT=$(PORT) JQ=$(JQ) MODEL_FILE=$(CURDIR)/src/model.jq PUBLIC_DIR=$(CURDIR)/public $(PYTHON) bin/server.py

model:
	$(JQ) --null-input --argjson params '{}' --from-file src/model.jq

test:
	./t/model-test.sh
	$(PYTHON) -m py_compile bin/server.py
	node --check public/app.js

http-test:
	JQ=$(JQ) PYTHON=$(PYTHON) ./tests/http-test.sh

ui-audit:
	node tests/ui-audit.mjs

check: test http-test ui-audit

container-test:
	./tests/container-test.sh
