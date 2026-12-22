# Written for GNU make 3.81, the version that ships with macOS.
#
# The project to sandbox is the directory make is called from, so use -f rather than -C:
#   cd ~/code/my-project && make -f ~/agent-sandbox/Makefile run
# or pass it: make run DIR=~/code/my-project

ROOT := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
DIR ?= .

export IMAGE := agent-sandbox
export NETWORK := agent-restricted
export PROXY := ai-proxy
export CLAUDE_VOLUME := agent-sandbox-claude
export CACHE_VOLUME := agent-sandbox-cache
export GVISOR_VOLUME := agent-sandbox-gvisor

ifeq ($(shell uname -s),Linux)
# Linux: rootless podman. There is no VM around the containers here, so what matters is that
# nothing runs as root on the host.
ENGINE := podman
HAS_RUNSC = test -x "$$(podman volume inspect -f '{{.Mountpoint}}' $(GVISOR_VOLUME) 2>/dev/null)/runsc"
NETWORK_OPTS :=
PROXY_NETWORK := podman
else
# macOS: docker in Colima. `colima` is the context of the default profile; for another one
# use CONTEXT=colima-<profile>.
export CONTEXT ?= colima
ENGINE := docker --context $(CONTEXT)
HAS_RUNSC = $(ENGINE) info -f '{{range $$name, $$_ := .Runtimes}}{{println $$name}}{{end}}' | grep -x runsc >/dev/null
# In isolated mode the VM itself has no address on the sandbox's network.
NETWORK_OPTS := -o com.docker.network.bridge.gateway_mode_ipv4=isolated
PROXY_NETWORK := bridge
endif

.DEFAULT_GOAL := help
.NOTPARALLEL:
.PHONY: help setup build install-gvisor proxy-up proxy-down proxy-logs run run-no-gvisor \
	verify status clean-tmp init-local

help: ## Show this list
	@awk -F ':.*## ' '/^[a-z-]+:.*## / {printf "  %-16s %s\n", $$1, $$2}' "$(ROOT)/Makefile"

setup: build proxy-up install-gvisor ## First-time setup

build: init-local ## Build the image, with the latest Claude Code
	$(ENGINE) build --build-arg CLAUDE_REFRESH="$$(date +%s)" \
	  --build-arg HOST_UID="$$(id -u)" --build-arg HOST_GID="$$(id -g)" \
	  -t $(IMAGE) "$(ROOT)"

install-gvisor: ## Install or update gVisor (on macOS, shows how to enable it)
	$(ENGINE) run --rm -i -u 0 -v $(GVISOR_VOLUME):/out $(IMAGE) bash -s < "$(ROOT)/scripts/install-gvisor.sh"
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
	  echo "      path: $$($(ENGINE) volume inspect -f '{{.Mountpoint}}' $(GVISOR_VOLUME))/runsc"; \
	  echo; \
	  echo 'If you already have settings under `docker:`, add the runtimes part to them.'; \
	  echo 'Then check everything with: make verify'; \
	fi

# The config is copied in rather than mounted, so Colima does not have to share this repo.
# Creating the network without NETWORK_OPTS is a fallback for docker before version 28.
proxy-up: init-local ## (Re)start the proxy, e.g. after a reboot or editing squid.conf
	@$(ENGINE) network inspect $(NETWORK) >/dev/null 2>&1 || \
	  $(ENGINE) network create --internal $(NETWORK_OPTS) $(NETWORK) || \
	  $(ENGINE) network create --internal $(NETWORK)
	@$(ENGINE) rm -f $(PROXY) >/dev/null 2>&1 || true
	$(ENGINE) create --name $(PROXY) --restart unless-stopped --dns 1.1.1.1 \
	  --network $(PROXY_NETWORK) docker.io/ubuntu/squid:latest
	$(ENGINE) cp "$(ROOT)/squid.conf" $(PROXY):/etc/squid/squid.conf
	$(ENGINE) network connect $(NETWORK) $(PROXY)
	$(ENGINE) start $(PROXY)

proxy-down: ## Stop the proxy
	-$(ENGINE) rm -f $(PROXY)

proxy-logs: ## Follow the proxy log: every host the agent contacts
	$(ENGINE) logs -f $(PROXY)

run: ## Open the sandbox in the current directory, or DIR=path
	@"$(ROOT)/scripts/run.sh" gvisor "$(DIR)"

run-no-gvisor: ## Same without gVisor, for debugging
	@"$(ROOT)/scripts/run.sh" no-gvisor "$(DIR)"

verify: ## Check the isolation from inside the sandbox (DIR=path as for run)
	@"$(ROOT)/scripts/run.sh" gvisor "$(DIR)" bash -s < "$(ROOT)/scripts/verify.sh"

status: ## Show proxy, network and gVisor status
	-@$(ENGINE) ps -a --filter name=$(PROXY) --format 'proxy:   {{.Names}} {{.Status}}'
	-@$(ENGINE) network inspect $(NETWORK) -f 'network: {{.Name}} internal={{.Internal}}'
	@$(HAS_RUNSC) && echo "gvisor:  enabled" || echo "gvisor:  not enabled"

clean-tmp: ## Delete the kept /tmp of a project (DIR=path as for run)
	@"$(ROOT)/scripts/run.sh" clean-tmp "$(DIR)"

init-local: ## Create your squid.conf and config.fish from the templates
	@cd "$(ROOT)" && for f in squid.conf config.fish; do \
	  test -f $$f || { cp $$f.example $$f && echo "created $$f"; }; \
	done
