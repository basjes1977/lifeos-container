#!/bin/bash
# 65-commonbook.sh - feature "commonbook": the two packages the Commonbook client for Claude Code needs, jq (its
# installer and the MCP headersHelper) and python3 (its hint hook). The agent has no sudo, so root installs them here
# at every start, from Alpine's signed package index, like the other features do. Nothing else: the client itself
# (skill, hook, MCP registration) is installed by the agent with Commonbook's own installer, see docs/ADD-ONS.md.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh
feature_on commonbook || exit 0

ensure_pkgs jq python3 || die "commonbook: jq and python3 were not installed"
log "commonbook: jq and python3 present for the Commonbook client (install it as $AGENT_USER, see docs/ADD-ONS.md)"
