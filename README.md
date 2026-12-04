# 🗺️ Dev Containers talk steps 🗺️

## 🏗️ Dev Containers installation 🏗️

- Container engine: Rancher Desktop (VM `vz`, engine `moby`, mount type `virtiofs`, admin access disabled)
- Docker context: `docker context use rancher-desktop`
- Registry: `docker login 95y036e0.gra7.container-registry.ovh.net`

## 🔥 Before the talk 🔥

- Prepare the machine from `main` (about 10 minutes): `./bin/prepare-talk.sh`
  - checks the container engine, warms the Docker build cache of every step, of the image built live in step-10 and of the step-09 template, pulls `postgres:18`, reports leftover demo containers
  - checks that the `vscode` volume holds the server of the installed VS Code and the extensions of the talk, and fills it when needed: a scratch container (no VS Code to open) downloads the current server and the extensions into the volume
  - the working tree is not touched (each step is exported with `git archive`)
  - the step branches are synced with `origin` first: missing local branches are created (e.g. `php/step-NN` on a fresh clone), the ones behind are fast-forwarded; a branch with local commits, or the checked-out one, is only reported
  - pins the feature versions in `.devcontainer/devcontainer-lock.json`, the lockfile VS Code reads at every open: without it a floating tag (`ghcr.io/devcontainers/features/java:1`) can resolve to another version than the warm-up and rebuild ~40 s of layers per step. Do not delete the file between the preparation and the talk; a full run rebuilds it with the versions of the day (it is gitignored: machine state, not talk content)
  - the cache is per step: each set of features builds its own image layers, warming one step does not warm the others
  - any change to a step configuration (`.devcontainer/`) invalidates the cache of that step: `./bin/prepare-talk.sh step-NN`
  - a new version of the dev container CLI also invalidates it: run the script again a few days before the talk
- VS Code cache only (`vscode` volume: VS Code server and extensions): `./bin/prepare-talk.sh --vscode`
  - one container is enough: the volume is shared by every dev container
  - a run limited to some steps (`./bin/prepare-talk.sh step-NN`) only checks the cache
- Block VS Code updates until the talk (`"update.mode": "manual"`): a new version needs a new server in the volume (`./bin/prepare-talk.sh --vscode` again)
- Do one rehearsal in VS Code (`git switch` + `Rebuild Container`)
- Do not run `docker system prune` / `docker builder prune` or a Rancher Desktop factory reset after the rehearsal
- On D-day: start Rancher Desktop before going on stage
- After step-08: stop the database container (`docker ps`, then `docker stop <name>`), `Rebuild Container` on another step does not stop it

## 🧹 Between talks 🧹

- Clean everything and recover disk space after each talk: see the `Clean Resources` section at the end of this file
- Run `./bin/prepare-talk.sh` again before the next talk

## 🐘 PHP variant 🐘

- `php/step-NN` branches: same talk with PHP, Composer and Symfony CLI instead of Java, Maven and JBang
- prepare with `TALK_VARIANT=php ./bin/prepare-talk.sh`, script of the talk in the README of `php/step-12`, details in [docs/php-variant.md](docs/php-variant.md)

## 📦 Talk resources 📦
  - one clone, one VS Code window: for each step, `git switch step-NN` then `SHIFT + CMD + P`: `Dev Containers: Rebuild Container`
    (`Reopen in Container` would reuse the container of the previous step: same folder, same config path)
  - open in Firefox:
    - https://github.com/devcontainers/feature-starter
    - https://github.com/philippart-s/feature-slidesk-talk
    - https://github.com/devcontainers/template-starter
    - https://github.com/philippart-s/dev-containers-template-talk
  - open a terminal on the host to compare with the containers:
    - `java --version` → Java 27 (host) vs Java 25 (step-00)
    - `ovhcloud version` → latest (host) vs v0.16.0 (containers)
    - `docker context ls` → Rancher Desktop, not Docker Desktop

## 🎉 Init Dev Containers 🎉

### 🪾 step-00 🪾
- Create the Dev Container configuration file: `SHIFT + CMD + P`: `Dev Containers: Add Dev Containers configuration Files...`
  - Choose `Java devcontainers`
  - additional options: `25-trixie`
  - install Maven
- Click `Reopen in Container` (or `SHIFT + CMD + P`: `Dev Containers: Reopen in Container`)
- Open the newly created configuration: `SHIFT + CMD + P`: `Dev Containers: Open Container Configuration File...`
- Test Java configuration:
  - `java --version` → Java 25 (Java 27 on the host)
  - `mvn --version`
  - test with "Hello, World" app: `01-java-hello-world`
  - display ubuntu version: `cat /etc/os-release`
- Remove the generated configuration before switching to step-02: `rm -rf .devcontainer`

### 🪾 step-01 🪾
- Result of step-00 (generated configuration), kept for reference: no live action

## ⚙️ Customize devcontainer.json ⚙️

### 🪾 step-02 🪾
- use Dev Container `base` image
- add java with
  - Maven 3.10.0
  - Java 27
- JBang 0.143.0 with SDKMan
- Set JBang in the path (to be accessible by the extension)
- Configure VSCode:
  - Java 27 path
  - JBang extension
- Test Jbang: `jbang hello@jbangdev world`

## 🧰 Add custom tool: OVHcloud CLI and Httpd 🧰

### 🪾 step-03 🪾
- create the installation script `install-ovh-cli.sh`
- add post command configuration `"OVHcloud CLI": "./.devcontainer/install-ovh-cli.sh"` && `"Httpd": "jbang app setup && jbang app install httpd@jbangdev"` in `postCreateCommand` configuration
- add httpd to PATH: `"PATH": "${containerEnv:PATH}:/usr/local/sdkman/candidates/jbang/current/bin"` in `remoteEnv` configuration
- test OVHcloud CLI: `ovhcloud version`
- test httpd: `httpd`

## 🧩 Create a feature 🧩

### 🪾 step-04 🪾

- create the `ovhcloud-cli` folder in the `.devcontainer` folder
- create the `devcontainer-features.json` file in the `.devcontainer/ovhcloud-cli` folder
- add `install.sh` file
- update the `devcontainer-features.json` file 
- update the `devcontainer.json` file to use the new feature

### 🪾 step-05 🪾

- create the feature-dev-containers-talk project, fork from https://github.com/devcontainers/feature-starter
- Allow GitHub Actions to create and approve pull requests should be enabled in the repository's `Settings > Actions > General > Workflow` permissions for auto generation of src/<feature>/README.md per Feature
- run manually the `release` workflow
- set the feature package public in the GH repository
- update the `devcontainer.json` file to use the deployed feature

## 🐳 Use custom images 🐳

### 🪾 step-06 🪾

- create the `Dockerfile`
- update the `devcontainer.json` file:
```json
"build": {
		"dockerfile": "Dockerfile"
	},
```
- create and push the image: `docker build -t 95y036e0.gra7.container-registry.ovh.net/library/dev-container-talk:1.2.1 .` && `docker push 95y036e0.gra7.container-registry.ovh.net/library/dev-container-talk:1.2.1`

### 🪾 step-07 🪾

- update the `devcontainer.json` file: `"image": "95y036e0.gra7.container-registry.ovh.net/library/dev-container-talk:1.2.1",`

### 🪾 step-08 🪾

- create the `docker-compose.yml` file
- update the `devcontainer.json` file: 
```json
"dockerComposeFile": "docker-compose.yml",
	"service": "devcontainer",
	"workspaceFolder": "/workspaces/${localWorkspaceFolderBasename}",
	
	"features": {
		"ghcr.io/robbert229/devcontainer-features/postgresql-client:1": {}
	},
```
- test PSQL connexion: `psql -h localhost -U postgres -d postgres`

## 🪄 Create & use template 🪄

### 🪾 step-09 🪾

- `CMD+SHIFT+P` && `Dev Containers: Add Dev Containers configuration Files...`
- `ghcr.io/philippart-s/dev-containers-template-talk/java-coding:latest`

## ⚡️ Optimization ⚡️

### 🪾 step-10 🪾

- update the `devcontainer.json` file to use custom image: `"image": "95y036e0.gra7.container-registry.ovh.net/library/dev-container-talk:1.2.1"`
- add Node and the dev container CLI (the CLI feature can no longer install Node by itself):
```json
"ghcr.io/devcontainers/features/node:1": {},
"ghcr.io/eliises/devcontainer-features/devcontainers-cli:1": {
			"version": "latest",
			"nodeVersion": "latest"
		}
```
- add Docker outside of Docker: `"ghcr.io/devcontainers/features/docker-outside-of-docker:1": {}` (the build uses the Rancher Desktop engine and its cache)
- create the image configuration `.devcontainer/image/devcontainer.json`: same tools without Docker outside of Docker and the dev container CLI
- build the image: `devcontainer build --workspace-folder . --config .devcontainer/image/devcontainer.json --push false --image-name 95y036e0.gra7.container-registry.ovh.net/library/devcontainer-base-image-talk:1.6.1`

### 🪾 step-11 🪾

- update the `devcontainer.json` file to use dev container image: `"image": "95y036e0.gra7.container-registry.ovh.net/library/devcontainer-base-image-talk:1.6.1"`

## 🔒 Security 🔒

### 🪾 step-12 🪾

- pin the image by digest (a tag can be moved on the registry, a digest cannot): `"image": "95y036e0.gra7.container-registry.ovh.net/library/devcontainer-base-image-talk:1.6.1@sha256:414a5d993ad93a3ee270f83dd8635a907a05cebb312900125d697a3109be9c0f"`
- run the container itself as a non-root user: `"containerUser": "vscode"`
- block `sudo` and setuid binaries: `"securityOpt": ["no-new-privileges"]`
- drop all Linux capabilities: `"runArgs": ["--cap-drop=ALL"]`
- `Rebuild Container`, then in the container terminal:
  - `id` and `ps -o user,pid,comm -p 1` → `vscode`, PID 1 included
  - `sudo -n id` → refused (`no new privileges` flag)
  - `grep CapEff /proc/self/status` → `0000000000000000`
  - `java scripts/HelloWorld.java` and `httpd` still work
- on the host: `docker inspect $(docker ps -q --filter label=devcontainer.local_folder=$PWD) --format '{{.Config.User}} {{.HostConfig.Privileged}} {{.HostConfig.CapDrop}} {{.HostConfig.SecurityOpt}}'`
- configurations with features: `devcontainer-lock.json` pins the version and digest of each feature and is meant to be committed with the code (this demo repository ignores it to keep the steps readable)
- more answers in [docs/security.md](https://github.com/philippart-s/dev-containers-talk/blob/main/docs/security.md)

## 🗑️ Clean Resources 🗑️

After the talk:

1. Close the VS Code window of the dev container: VS Code stops the container
2. Back on `main` (the scripts only exist there): `git switch main`
3. Check what will be removed: `./bin/clean-talk.sh --dry-run`
4. Remove it: `./bin/clean-talk.sh` (`--yes` without confirmation)
   - demo containers, including the step-08 `postgres:18` database (`Rebuild Container` and closing VS Code do not stop it)
   - step-08 compose network
   - talk images of both variants (VS Code builds, `bin/prepare-talk.sh` builds, Harbor images, `mcr.microsoft.com/devcontainers` base images, `postgres`)
   - old step-10 Docker in Docker volume and unused anonymous volumes
   - the whole Docker build cache, other projects included (Docker cannot prune it per project)
   - then gives the freed space back to macOS (`fstrim` of the Rancher Desktop VM disk, no admin rights needed)
5. To also remove the VS Code server and extensions cache: `./bin/clean-talk.sh --all` (removes the `vscode` volume, the next `./bin/prepare-talk.sh` fills it again)
6. Check the result: `docker system df`, and the size of the VM disk on macOS: `du -sh ~/Library/Application\ Support/rancher-desktop/lima/0/diffdisk`
7. Turn VS Code updates back on if they were blocked for the talk (`"update.mode"`)
