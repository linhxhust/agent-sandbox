# Written for GNU make 3.81, the version that ships with macOS.
#
# The project to sandbox is the directory make is called from, so use -f rather than -C:
#   cd ~/code/my-project && make -f ~/agent-sandbox/Makefile run
# or pass it: make run DIR=~/code/my-project

ROOT := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
DIR ?= .

# `colima` is the default Colima profile; for another one use CONTEXT=colima-<profile>.
export CONTEXT ?= colima
export IMAGE := agent-sandbox
export NETWORK := agent-restricted
export PROXY := ai-proxy
export CLAUDE_VOLUME := agent-sandbox-claude
GVISOR_VOLUME := agent-sandbox-gvisor

DOCKER := docker --context $(CONTEXT)
HAS_RUNSC = $(DOCKER) info -f '{{range $$name, $$_ := .Runtimes}}{{println $$name}}{{end}}' | grep -x runsc >/dev/null

.DEFAULT_GOAL := help
.NOTPARALLEL:
.PHONY: help setup build install-gvisor proxy-up proxy-down proxy-logs run run-no-gvisor \
	verify status init-local

help: ## Show this list
	@awk -F ':.*## ' '/^[a-z-]+:.*## / {printf "  %-16s %s\n", $$1, $$2}' "$(ROOT)/Makefile"

setup: build proxy-up install-gvisor ## First-time setup

build: init-local ## Build the image, with the latest Claude Code
	$(DOCKER) build --build-arg CLAUDE_REFRESH="$$(date +%s)" \
	  --build-arg HOST_UID="$$(id -u)" --build-arg HOST_GID="$$(id -g)" \
	  -t $(IMAGE) "$(ROOT)"

install-gvisor: ## Install or update gVisor, and show how to enable it in Colima
	$(DOCKER) run --rm -i -u 0 -v $(GVISOR_VOLUME):/out $(IMAGE) bash -s < "$(ROOT)/scripts/install-gvisor.sh"
	@if $(HAS_RUNSC); then \
	  echo "gVisor is enabled."; \
	else \
	  echo; \
	  echo 'One manual step left. Run `colima stop && colima start --edit` (this stops your'; \
	  echo 'other containers too) and replace the line `docker: {}` with:'; \
	  echo; \
	  echo 'docker:'; \
	  echo '  runtimes:'; \
	  echo '    runsc:'; \
	  echo "      path: $$($(DOCKER) volume inspect -f '{{.Mountpoint}}' $(GVISOR_VOLUME))/runsc"; \
	  echo; \
	  echo 'If you already have settings under `docker:`, add the runtimes part to them.'; \
	  echo 'Then check everything with: make verify'; \
	fi

# The config is copied in rather than mounted, so Colima does not have to share this repo.
# In isolated mode the VM itself has no address on the sandbox's network; docker before
# version 28 does not support it, hence the fallback.
proxy-up: init-local ## (Re)start the proxy, e.g. after editing squid.conf
	@$(DOCKER) network inspect $(NETWORK) >/dev/null 2>&1 || \
	  $(DOCKER) network create --internal -o com.docker.network.bridge.gateway_mode_ipv4=isolated $(NETWORK) || \
	  $(DOCKER) network create --internal $(NETWORK)
	@$(DOCKER) rm -f $(PROXY) >/dev/null 2>&1 || true
	$(DOCKER) create --name $(PROXY) --restart unless-stopped --dns 1.1.1.1 ubuntu/squid:latest
	$(DOCKER) cp "$(ROOT)/squid.conf" $(PROXY):/etc/squid/squid.conf
	$(DOCKER) network connect $(NETWORK) $(PROXY)
	$(DOCKER) start $(PROXY)

proxy-down: ## Stop the proxy
	-$(DOCKER) rm -f $(PROXY)

proxy-logs: ## Follow the proxy log: every host the agent contacts
	$(DOCKER) logs -f $(PROXY)

run: ## Open the sandbox in the current directory, or DIR=path
	@"$(ROOT)/scripts/run.sh" gvisor "$(DIR)"

run-no-gvisor: ## Same without gVisor, for debugging
	@"$(ROOT)/scripts/run.sh" no-gvisor "$(DIR)"

verify: ## Check the isolation from inside the sandbox (DIR=path as for run)
	@"$(ROOT)/scripts/run.sh" gvisor "$(DIR)" bash -s < "$(ROOT)/scripts/verify.sh"

status: ## Show proxy, network and gVisor status
	-@$(DOCKER) ps -a --filter name=$(PROXY) --format 'proxy:   {{.Names}} {{.Status}}'
	-@$(DOCKER) network inspect $(NETWORK) -f 'network: {{.Name}} internal={{.Internal}}'
	@$(HAS_RUNSC) && echo "gvisor:  enabled" || echo "gvisor:  not enabled"

init-local: ## Create your squid.conf and config.fish from the templates
	@cd "$(ROOT)" && for f in squid.conf config.fish; do \
	  test -f $$f || { cp $$f.example $$f && echo "created $$f"; }; \
	done
