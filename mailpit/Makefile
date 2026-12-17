# The Mac's one shared Mailpit. README.md explains it.
URL := http://localhost:8025/mailpit/

.PHONY: up down open logs update clear status

up: ## Start it (mail is kept)
	docker compose up -d
	@echo "\n  Mailpit  $(URL)\n  SMTP     host.docker.internal:1025 (from a container), 127.0.0.1:1025 (from the Mac)\n"

down: ## Stop it (mail is kept)
	docker compose down

open: ## Open the UI
	open $(URL)

logs: ## Follow the log
	docker compose logs -f mailpit

update: ## Pull a newer image and restart on it
	docker compose pull && docker compose up -d

clear: ## Delete every message
	curl -fsS -X DELETE $(URL)api/v1/messages && echo "  all messages deleted"

status: ## Is it running, and how many messages does it hold?
	@docker ps --filter name=^mailpit$$ --format '{{.Names}}  {{.Status}}'
	@curl -fsS $(URL)api/v1/messages?limit=1 | python3 -c 'import sys,json; print("  messages:", json.load(sys.stdin)["total"])'
