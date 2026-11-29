#!/bin/bash
# Prepares the demo machine before the talk:
#   - checks the container engine (Rancher Desktop) and the tools,
#   - warms the Docker build cache of each step, of the image built live in step-10 and of the step-09 template,
#   - pulls the images used outside of a build (postgres for step-08),
#   - checks that the VS Code server and the extensions of the talk are in the `vscode` volume,
#     and fills it when needed (full run only): opens step-11 in a VS Code dev container, to be closed afterwards,
#   - reports leftover demo containers.
# The dev container CLI runs with the host's Node, or, when the host has no Node, in a small helper
# image (node + docker CLI) that talks to the same daemon through the context socket.
# The working tree is not touched: each step is exported with `git archive` into a temporary folder.
#
# Usage:
#   ./bin/prepare-talk.sh                 # every step + template + images + VS Code cache
#   ./bin/prepare-talk.sh step-06 step-10 # only these steps (after a change in their .devcontainer/)
#   TALK_VARIANT=php ./bin/prepare-talk.sh  # PHP variant: php/step-NN branches + php-coding template (docs/php-variant.md)
#   ./bin/prepare-talk.sh --vscode          # only the VS Code cache (`vscode` volume)

set -uo pipefail

# step-00 has no configuration (created live), step-01 holds its result; step-09 is the template, warmed apart
# VSCODE_EXTENSIONS: extensions VS Code installs in the dev containers, cached in the `vscode` volume
case "${TALK_VARIANT:-java}" in
  java) PREFIX="";     TEMPLATE_ID=java-coding; TEMPLATE_ARGS='{"imageVariant":"bullseye"}'
        VSCODE_EXTENSIONS=(vscjava.vscode-java-pack jbangdev.jbang-vscode) ;;
  php)  PREFIX="php/"; TEMPLATE_ID=php-coding;  TEMPLATE_ARGS='{"imageVariant":"noble"}'
        VSCODE_EXTENSIONS=(bmewburn.vscode-intelephense-client xdebug.php-debug) ;;
  *) echo "❌ Unknown TALK_VARIANT: $TALK_VARIANT (java or php)"; exit 1 ;;
esac
ALL_STEPS=()
for n in 01 02 03 04 05 06 07 08 10 11 12; do ALL_STEPS+=("${PREFIX}step-$n"); done
TEMPLATE="ghcr.io/philippart-s/dev-containers-template-talk/$TEMPLATE_ID:latest"
PULL_IMAGES=(postgres:18)
# The dev container CLI is a Node app that shells out to `docker`/`docker compose`. When the host has no
# Node, it runs in a small helper image that talks to the same daemon through the context socket, with the
# same workspace paths. The talk registries allow anonymous pulls, so no host docker config is mounted.
HOST_NODE=true
command -v npx > /dev/null 2>&1 || HOST_NODE=false
NODE_CLI_IMAGE=dev-containers-talk/prepare-node:latest
NODE_CLI_SOCK=""

REPO_ROOT="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)" || exit 1
# Fixed path: for compose configs (step-08) the CLI names an extra image after the folder path,
# a stable path makes each run replace that image instead of adding a new one.
TMP_ROOT="${TMPDIR:-/tmp}"
WORK_DIR="${TMP_ROOT%/}/dev-containers-talk-prepare"
# Kept after the run: it is the workspace of the dev container opened by --vscode
VSCODE_DIR="${TMP_ROOT%/}/dev-containers-talk-vscode"
VSCODE_TIMEOUT=900
rm -rf "$WORK_DIR" && mkdir -p "$WORK_DIR"
FAILURES=()
SUMMARY=()

info()  { printf '\033[1;34m▶ %s\033[0m\n' "$*"; }
ok()    { printf '  ✅ %s\n' "$*"; }
warn()  { printf '  ⚠️  %s\n' "$*"; }
fail()  { printf '  ❌ %s\n' "$*"; }

# The CLI helper image, built once: node + docker CLI (buildx/compose plugins) + the dev container CLI.
# PREPARE_NODE_REBUILD=1 rebuilds it (refreshes the CLI version).
ensure_node_image() {
  if docker image inspect "$NODE_CLI_IMAGE" > /dev/null 2>&1 && [ -z "${PREPARE_NODE_REBUILD:-}" ]; then
    return 0
  fi
  info "Helper image $NODE_CLI_IMAGE (node + docker CLI)"
  docker build -t "$NODE_CLI_IMAGE" - <<'EOF'
FROM node:22
COPY --from=docker:27.3.1-cli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=docker:27.3.1-cli /usr/local/libexec/docker/cli-plugins /usr/local/libexec/docker/cli-plugins
RUN npm install -g @devcontainers/cli
EOF
}

# The dev container CLI: the host's Node when there is one, otherwise the helper image. Its workspace
# paths must be the host's (same daemon, so the same folders for the containers it creates).
devcontainer_cli() {
  if $HOST_NODE; then
    npx -y @devcontainers/cli "$@"
    return
  fi
  docker run --rm -i \
    -v "$NODE_CLI_SOCK:/var/run/docker.sock" \
    -e DOCKER_HOST=unix:///var/run/docker.sock \
    -v "${TMP_ROOT%/}:${TMP_ROOT%/}" \
    "$NODE_CLI_IMAGE" \
    devcontainer "$@"
}

check_environment() {
  info "Container engine"
  if ! docker info > /dev/null 2>&1; then
    fail "Docker engine unreachable (context: $(docker context show 2>/dev/null)). Start Rancher Desktop, then: docker context use rancher-desktop"
    exit 1
  fi
  ok "context $(docker context show), $(docker info --format '{{.OperatingSystem}}, {{.NCPU}} CPUs')"
  if $HOST_NODE; then
    ok "dev container CLI $("devcontainer_cli" --version 2>/dev/null)"
  else
    # No Node on the host: the helper needs the daemon's unix socket and the workspace root, on the same
    # path as on the host.
    local ctx_host
    ctx_host=$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null)
    case "$ctx_host" in
      unix://*) NODE_CLI_SOCK="${ctx_host#unix://}" ;;
      *) fail "no Node on the host and the context $(docker context show) is not a unix socket ($ctx_host): the CLI cannot run in a helper container"; exit 1 ;;
    esac
    if [ ! -S "$NODE_CLI_SOCK" ]; then
      fail "no Node on the host and the context socket $NODE_CLI_SOCK is missing (context: $(docker context show))"
      exit 1
    fi
    ensure_node_image || { fail "helper image $NODE_CLI_IMAGE, context: $(docker context show)"; exit 1; }
    ok "dev container CLI in $NODE_CLI_IMAGE $("devcontainer_cli" --version 2>/dev/null)"
  fi

  info "Branches"
  git -C "$REPO_ROOT" fetch -q origin || warn "git fetch failed, using local branches"
  for step in "${STEPS[@]}"; do
    if ! git -C "$REPO_ROOT" rev-parse -q --verify "$step" > /dev/null; then
      fail "$step: local branch not found"
      FAILURES+=("$step")
      continue
    fi
    behind=$(git -C "$REPO_ROOT" rev-list --count "$step..origin/$step" 2>/dev/null || echo 0)
    [ "$behind" -gt 0 ] && warn "$step is $behind commit(s) behind origin/$step (run bin/automatic-branches-pull.sh)"
  done
}

# $1: label, $2: folder to build, then extra arguments for `devcontainer build`
build() {
  local label=$1 dir=$2 start rc
  shift 2
  start=$(date +%s)
  # stable image name: each run replaces the previous image instead of adding a new vsc-<folder>-<hash> one
  devcontainer_cli build --workspace-folder "$dir" --image-name "dev-containers-talk/$label:prepare" "$@" > "$WORK_DIR/$label.log" 2>&1
  report "$label" $? "$start"
}

# $1: label, $2: exit code, $3: start time
report() {
  local label=$1 rc=$2 seconds=$(( $(date +%s) - $3 ))
  if [ "$rc" -eq 0 ]; then
    ok "$label (${seconds}s)"
    SUMMARY+=("$label ✅ ${seconds}s")
  else
    fail "$label (${seconds}s), log: $WORK_DIR/$label.log"
    SUMMARY+=("$label ❌ ${seconds}s")
    FAILURES+=("$label")
  fi
}

warm_steps() {
  info "Build cache of the steps"
  for step in "${STEPS[@]}"; do
    git -C "$REPO_ROOT" rev-parse -q --verify "$step" > /dev/null || continue
    mkdir -p "$WORK_DIR/$step"
    git -C "$REPO_ROOT" archive "$step" | tar -x -C "$WORK_DIR/$step"
    build "$step" "$WORK_DIR/$step"
  done
}

# step-10 builds the image of step-11 live, from its dev container (Docker outside of Docker: same engine and
# build cache as the host). The same build run from the host does not reuse the cache entries of a build run from
# the container, and the other way round (measured: the feature files mounted in the build differ, most likely by
# owner), so the warm-up runs the build from a step-10 dev container too, as on stage.
warm_step10_image() {
  local dir="$WORK_DIR/${PREFIX}step-10" label="${PREFIX}step-10-image" start rc
  local id_label="dev-containers-talk.prepare=step-10"
  [ -f "$dir/.devcontainer/image/devcontainer.json" ] || return 0
  info "Build cache of the image built live in ${PREFIX}step-10 (from its dev container)"
  start=$(date +%s)
  devcontainer_cli up --workspace-folder "$dir" --id-label "$id_label" --skip-post-create > "$WORK_DIR/$label.log" 2>&1 &&
    devcontainer_cli exec --workspace-folder "$dir" --id-label "$id_label" bash -lc \
      "devcontainer build --workspace-folder . --config .devcontainer/image/devcontainer.json --image-name dev-containers-talk/$label:prepare" \
      >> "$WORK_DIR/$label.log" 2>&1
  rc=$?
  docker rm -f $(docker ps -aq --filter "label=$id_label") > /dev/null 2>&1
  report "$label" $rc "$start"
}

warm_template() {
  info "Build cache of the step-09 template ($TEMPLATE_ID)"
  local label="${PREFIX}step-09-template"
  local dir="$WORK_DIR/$label"
  mkdir -p "$dir"
  if ! devcontainer_cli templates apply -t "$TEMPLATE" -w "$dir" -a "$TEMPLATE_ARGS" > "$WORK_DIR/$label-apply.log" 2>&1; then
    fail "template apply, log: $WORK_DIR/$label-apply.log"
    FAILURES+=("$label")
    return
  fi
  build "$label" "$dir"
}

pull_images() {
  info "Images used outside of a build"
  for image in "${PULL_IMAGES[@]}"; do
    if docker pull -q "$image" > /dev/null 2>&1; then
      ok "$image"
    else
      fail "$image"
      FAILURES+=("$image")
    fi
  done
}

code_cli() {
  local app
  if command -v code > /dev/null 2>&1; then command -v code; return; fi
  for app in "/Applications/Visual Studio Code.app" "$HOME/Applications/Visual Studio Code.app"; do
    [ -x "$app/Contents/Resources/app/bin/code" ] && { echo "$app/Contents/Resources/app/bin/code"; return; }
  done
  return 1
}

# Prints what the `vscode` volume lacks for the local VS Code and the extensions of the variant (nothing = complete).
# The volume is read through an image already present, to avoid pulling one.
vscode_cache_missing() {
  local commit=$1 probe content ext
  if ! docker volume inspect vscode > /dev/null 2>&1; then echo "the vscode volume"; return; fi
  probe=$(docker images --format '{{.Repository}}:{{.Tag}}' | grep -E '^(dev-containers-talk/|postgres:|mcr\.microsoft\.com/devcontainers/)' | head -1)
  if [ -z "$probe" ]; then echo "(no local image to read the volume)"; return; fi
  content=$(docker run --rm --entrypoint ls -v vscode:/v "$probe" -1 /v/vscode-server/bin/linux-arm64 /v/vscode-server/extensionsCache 2>/dev/null)
  grep -qx "$commit" <<< "$content" || echo "VS Code server $commit"
  for ext in "${VSCODE_EXTENSIONS[@]}"; do
    grep -q "^$ext-" <<< "$content" || echo "$ext"
  done
}

check_vscode_cache() {
  info "VS Code cache (vscode volume)"
  local code commit missing
  if ! code=$(code_cli); then warn "VS Code CLI not found, cache not checked"; VSCODE_TODO=true; return; fi
  read -r version commit < <("$code" --version | head -2 | tr '\n' ' ')
  missing=$(vscode_cache_missing "$commit")
  if [ -z "$missing" ]; then
    ok "VS Code $version server and extensions (${VSCODE_EXTENSIONS[*]})"
  else
    warn "missing for VS Code $version: $(tr '\n' ',' <<< "$missing" | sed 's/,$//; s/,/, /g')"
    VSCODE_TODO=true
  fi
}

# Opens step-11 (its image carries every extension of the variant) in a VS Code dev container,
# then waits until the server and the extensions are in the `vscode` volume.
fill_vscode_cache() {
  info "Filling the VS Code cache with ${PREFIX}step-11"
  local code version commit dir hex waited=0 missing
  code=$(code_cli) || { fail "VS Code CLI not found"; return 1; }
  read -r version commit < <("$code" --version | head -2 | tr '\n' ' ')
  missing=$(vscode_cache_missing "$commit")
  if [ -z "$missing" ]; then ok "already complete for VS Code $version"; return; fi
  dir="$VSCODE_DIR/${PREFIX}step-11"
  rm -rf "$dir" && mkdir -p "$dir"
  git -C "$REPO_ROOT" archive "${PREFIX}step-11" | tar -x -C "$dir" || { fail "${PREFIX}step-11: local branch not found"; return 1; }
  # Undocumented URI scheme of the Dev Containers extension: dev-container+<JSON in hex>/<folder in the container>.
  # The Docker context must be in the JSON: opened this way, the extension skips its own context detection
  # and falls back to the `default` context (/var/run/docker.sock, absent with Rancher Desktop).
  hex=$(printf '{"hostPath":"%s","localDocker":false,"settings":{"context":"%s"}}' "$dir" "$(docker context show)" | xxd -p | tr -d '\n')
  "$code" --new-window --folder-uri "vscode-remote://dev-container+$hex/workspaces/$(basename "$dir")"
  echo "  VS Code opens ${PREFIX}step-11 in a dev container, waiting for: $(tr '\n' ',' <<< "$missing" | sed 's/,$//; s/,/, /g')"
  while [ -n "$missing" ] && [ $waited -lt $VSCODE_TIMEOUT ]; do
    sleep 10; waited=$((waited + 10))
    missing=$(vscode_cache_missing "$commit")
  done
  if [ -n "$missing" ]; then
    fail "still missing after ${VSCODE_TIMEOUT}s: $(tr '\n' ' ' <<< "$missing")"
    return 1
  fi
  ok "VS Code $version server and extensions cached (${waited}s), you can close the VS Code window"
}

check_leftovers() {
  info "Leftover demo containers"
  local running
  running=$(docker ps --format '{{.Names}} ({{.Image}})' | grep -iE 'devcontainer|vsc-' || true)
  if [ -n "$running" ]; then
    warn "still running (docker stop <name> to free memory):"
    printf '     %s\n' "$running"
  else
    ok "none"
  fi
}

VSCODE_TODO=false
if [ "${1:-}" = "--vscode" ]; then
  docker info > /dev/null 2>&1 || { fail "Docker engine unreachable: start Rancher Desktop"; exit 1; }
  fill_vscode_cache || exit 1
  exit 0
fi

if [ $# -gt 0 ]; then
  STEPS=("$@")
  FULL=false
else
  STEPS=("${ALL_STEPS[@]}")
  FULL=true
fi

check_environment
warm_steps
warm_step10_image
if $FULL; then
  warm_template
  pull_images
fi
check_vscode_cache
# Full run: fill the cache when it is incomplete (a partial run only reports it)
if $FULL && $VSCODE_TODO && code_cli > /dev/null; then
  if fill_vscode_cache; then
    VSCODE_TODO=false
    SUMMARY+=("vscode-cache ✅")
  else
    SUMMARY+=("vscode-cache ❌")
    FAILURES+=("vscode-cache")
  fi
fi
check_leftovers

info "Summary"
printf '  %s\n' "${SUMMARY[@]}"
if $VSCODE_TODO; then
  echo
  echo "  VS Code cache incomplete: ${TALK_VARIANT:+TALK_VARIANT=$TALK_VARIANT }./bin/prepare-talk.sh --vscode (or one rehearsal in VS Code)"
fi
if [ ${#FAILURES[@]} -gt 0 ]; then
  echo
  fail "failed: ${FAILURES[*]} (logs in $WORK_DIR)"
  exit 1
fi
rm -rf "$WORK_DIR"
