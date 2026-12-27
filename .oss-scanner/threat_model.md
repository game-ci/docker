# Threat model: game-ci/docker

## What this project does and where untrusted input enters

This repository holds the Dockerfiles and workflows that build and publish the `unityci/base`, `unityci/hub`
and `unityci/editor` images on Docker Hub. `unityci/editor` alone has been pulled over 16 million times.
Companies and hobbyists build Unity games in these images, usually in CI.
The running container then holds Unity credentials, signing keys and the game's source code.

The main risk is the supply chain: a tampered image reaches everyone who uses it.

Treat these as untrusted:

- Everything downloaded during an image build, above all over plain HTTP or without a checksum or signature.
- `repository_dispatch` payloads, issue and pull request contents, and branch names that workflows use.
- Files and environment variables that a build job brings into a running container.

Trusted: maintainers with write access, GitHub's hosted runners, Docker Hub, and Ubuntu's signed package indexes.
Unity's download servers are trusted to be honest. The connection to them is not.

## Components that matter most

1. `images/ubuntu/*/Dockerfile`: downloads, checks, file permissions, and wrapper scripts such as `unity-editor`.
2. The C module `nss_currentuser.c`, embedded in `images/ubuntu/base/Dockerfile`.
   It is loaded by every process in the container that looks up a user.
3. `.github/workflows/`: publishing credentials, how payload values reach shell commands,
   and anything a pull request from a fork can trigger.
4. `images/windows/**`: the Windows Dockerfiles and their PowerShell scripts.

## Components that matter least

- `reference-project/` and `reference-project-test/` are test projects and out of scope.
- `.github/workflows/actions/report-to-backend/dist/` is a generated bundle. Report the flaw in `index.js` instead.
- Vulnerabilities inside Unity, the Android SDK or Ubuntu packages are out of scope. Please report those upstream.
  How these images fetch, configure or expose them is in scope.

## How to exercise it

- This environment starts from the latest published `unityci/base` image, which can be older than this checkout.
- The NSS module is built from this checkout and active. Its source and debug build are in `/opt/nss/`.
- `hadolint` and `shellcheck` are installed. Run actionlint as `actionlint .github/workflows/*.yml`.
- `.github/workflows/scripts/ubuntu_editor_target_platforms.test.sh` tests the platform list.
- The hub and editor images cannot be built here, because that needs Unity's servers.
  Reasoning from the Dockerfile is fine for those. Please say so in the report.

## How we rate severity

- Critical: an outsider can publish or alter an image, or read a publishing credential.
- High: someone on the network can alter what goes into a published image,
  or default use of an image exposes the user's secrets.
- Medium: a non-root user in the container gains root, or an unverified download over HTTPS.
- Low: hardening, such as extra packages, or pinning a tag that is already fetched securely.

## Not a vulnerability

- The container running as root by default. Many users' builds depend on it.
- World-writable cache, home and SDK folders on their own. Containers may run under any user id and hold one build.
  It does become one when a less trusted process can use them against a more trusted one.
- Old software that an old Unity version requires, as long as it is fetched securely.
