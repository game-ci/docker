# Builds this repository for Anthropic's OSS Scanner (https://red.anthropic.com/oss-scanner/).
# The scan itself runs offline, so everything the checks need is fetched here.
# Not named "Dockerfile", because the Test workflow builds every image when a file of that name changes.
#
# It starts from our published base image, so the scanner sees a real one instead of only its Dockerfile.
# Hub and editor images are left out: they hold Unity's own software, which is not ours to have scanned.
FROM node:24-bookworm-slim AS node
FROM hadolint/hadolint:v2.17.0-debian AS hadolint
FROM rhysd/actionlint:1.7.12 AS actionlint

FROM unityci/base:latest

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
 && apt-get install -y --no-install-recommends gcc libc6-dev shellcheck \
 && rm -rf /var/lib/apt/lists/*

COPY --from=node /usr/local/ /usr/local/
COPY --from=hadolint /bin/hadolint /usr/local/bin/hadolint
COPY --from=actionlint /usr/local/bin/actionlint /usr/local/bin/actionlint

COPY . /src
WORKDIR /src

RUN cd .github/workflows/actions/report-to-backend && npm ci && npm run build

# Compile and install the module that images/ubuntu/base/Dockerfile embeds, as that file does.
# The published image can be older than this checkout, and then lacks it.
RUN mkdir -p /opt/nss \
 && awk '/^COPY <<.EOF. \/src\/nss_currentuser.c$/ { copying = 1; next } /^EOF$/ { copying = 0 } copying' \
      images/ubuntu/base/Dockerfile > /opt/nss/nss_currentuser.c \
 && test -s /opt/nss/nss_currentuser.c \
 && gcc -shared -fPIC -g -Wall -Wextra -Werror -Wl,-soname,libnss_currentuser.so.2 \
      -o /opt/nss/libnss_currentuser.so.2 /opt/nss/nss_currentuser.c \
 && cp /opt/nss/libnss_currentuser.so.2 /usr/local/lib/ \
 && ldconfig \
 && { grep -Eq '^passwd:.* currentuser$' /etc/nsswitch.conf || sed -i -E 's/^(passwd:.*)$/\1 currentuser/' /etc/nsswitch.conf; } \
 && test "$(setpriv --reuid 4242 --clear-groups whoami)" = unity

# Prove the image works, without letting a finding fail the build.
RUN .github/workflows/scripts/ubuntu_editor_target_platforms.test.sh || echo "WARNING: the platform list tests failed"
RUN actionlint .github/workflows/*.yml || echo "WARNING: actionlint reported findings"
RUN hadolint --no-fail images/ubuntu/*/Dockerfile
