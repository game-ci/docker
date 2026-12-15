ARG baseImage="unityci/base"
FROM $baseImage
# Hub 3.7.0 looked up releases without entitlements, so it could not find XLTS releases
# (such as 6000.0.86f1) and fell back to generated metadata with the wrong Android JDK and NDK.
# Hub 3.22.0 and later refuse XLTS releases without a licence ("not entitled to editor"),
# and Hub 4 drops the headless interface that these images use.
ARG hubVersion="3.21.3"

# Hub dependencies
# libglib2.0-bin satisfies Hub's "kde-cli-tools | ... | libglib2.0-bin" dependency without pulling in KDE
RUN apt-get -q update \
 && apt-get -q install -y --no-install-recommends --allow-downgrades zenity libgbm1 gnupg libglib2.0-bin \
 && apt-get clean

# Install Unity Hub
# https://docs.unity3d.com/hub/manual/InstallHub.html#install-hub-linux
RUN wget -qO - https://hub.unity3d.com/linux/keys/public | gpg --dearmor | tee /usr/share/keyrings/Unity_Technologies_ApS.gpg > /dev/null \
 && sh -c 'echo "deb [signed-by=/usr/share/keyrings/Unity_Technologies_ApS.gpg] https://hub.unity3d.com/linux/repos/deb stable main" > /etc/apt/sources.list.d/unityhub.list' \
 && sh -c 'echo "deb [signed-by=/usr/share/keyrings/Unity_Technologies_ApS.gpg] https://hub.unity3d.com/linux/repos/deb unstable main" > /etc/apt/sources.list.d/unityhub-beta.list' \
 && apt-get -q update \
 && apt-get -q install -y --no-install-recommends "unityhub=$hubVersion" \
 && apt-get clean \
 && test -x /usr/lib/unityhub/unityhub-bin

# Bug in xvfb-run that causes it to redirect stderr to stdout. We want it separate
RUN sed -i 's/^\(.*DISPLAY=:.*XAUTHORITY=.*\)\( "\$@" \)2>&1$/\1\2/' /usr/bin/xvfb-run

# Alias to "unity-hub" with default params
RUN printf '#!/bin/bash\nxvfb-run -a /usr/lib/unityhub/unityhub-bin --no-sandbox --headless "$@" 2>/dev/null\n' > /usr/bin/unity-hub \
 && chmod +x /usr/bin/unity-hub

# Configure
RUN mkdir -p "${UNITY_PATH}/editors" \
 && unity-hub install-path --set "${UNITY_PATH}/editors/" \
 && test "$(unity-hub install-path --get)" = "${UNITY_PATH}/editors/" \
 && find /tmp -mindepth 1 -delete
