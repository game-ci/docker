ARG hubImage="unityci/hub"
ARG baseImage="unityci/base"

###########################
#         Builder         #
###########################

FROM $hubImage AS builder

# Unity Hub can stall on a download without exiting or printing anything.
# Stop each install after this long, so the build fails and is retried
# instead of holding a runner until the job times out.
ARG installTimeout="60m"

# Install editor
ARG version
ARG changeSet
RUN timeout --kill-after=1m "$installTimeout" unity-hub install --version "$version" --changeset "$changeSet" > /var/log/install-editor.log 2>&1; \
    status=$?; \
    cat /var/log/install-editor.log; \
    if [ "$status" -eq 124 ] || [ "$status" -eq 137 ]; then echo "Installing the editor timed out after $installTimeout"; fi; \
    [ "$status" -eq 0 ] \
  && ! grep -Eq 'Failed to install|Error while installing an editor|Completed with errors' /var/log/install-editor.log \
  && test -d "/opt/unity/editors/$version/Editor" \
  && test -f "/opt/unity/editors/$version/modules.json"

# Install modules for that editor
ARG module="non-existent-module"
RUN for mod in $module; do \
      if [ "$mod" = "base" ] ; then \
        echo "running default modules for this baseOs"; \
      else \
        timeout --kill-after=1m "$installTimeout" unity-hub install-modules --version "$version" --module "$mod" --childModules > /var/log/install-module-${mod}.log 2>&1; \
        status=$?; \
        cat /var/log/install-module-${mod}.log; \
        if [ "$status" -eq 124 ] || [ "$status" -eq 137 ]; then echo "Installing module $mod timed out after $installTimeout"; exit 1; fi; \
        if grep -Eq 'Missing module|Completed with errors|Failed to execute the command due the following|^Error:' /var/log/install-module-${mod}.log; then \
          exit 1; \
        fi; \
      fi \
    done \
	# Set execute permissions for modules
	&& chmod -R 755 /opt/unity/editors/$version/Editor/Data/PlaybackEngines

# Linux and Windows images also get that platform's dedicated server module; CoreCLR images get its CoreCLR variant.
RUN if ! echo "$version-$module" | grep -qP '^(2021.2.(?![0-4](?![0-9]))|2021.[3-9]|202[2-9]|[6-9][0-9]{3}|[1-9][0-9]{4,}).*linux'; then \
      exit 0; \
    fi; \
    case "$module" in \
      *-coreclr) serverModule="linux-server-coreclr" ;; \
      *) serverModule="linux-server" ;; \
    esac; \
    if jq -e --arg id "$serverModule" 'any(.[]; .id == $id and .selected == true)' "/opt/unity/editors/$version/modules.json" > /dev/null; then \
      echo "$serverModule already selected; skipping auto-install"; \
      exit 0; \
    fi; \
    timeout --kill-after=1m "$installTimeout" unity-hub install-modules --version "$version" --module "$serverModule" --childModules > "/var/log/install-module-$serverModule.log" 2>&1; \
    status=$?; \
    cat "/var/log/install-module-$serverModule.log"; \
    if [ "$status" -eq 124 ] || [ "$status" -eq 137 ]; then echo "Installing module $serverModule timed out after $installTimeout"; exit 1; fi; \
    ! grep -Eq 'Missing module|Completed with errors|Failed to execute the command due the following|^Error:' "/var/log/install-module-$serverModule.log";

RUN if ! echo "$version-$module" | grep -qP '^(2021.2.(?![0-4](?![0-9]))|2021.[3-9]|202[2-9]|[6-9][0-9]{3}|[1-9][0-9]{4,}).*windows'; then \
      exit 0; \
    fi; \
    case "$module" in \
      *-coreclr) serverModule="windows-server-coreclr" ;; \
      *) serverModule="windows-server" ;; \
    esac; \
    if jq -e --arg id "$serverModule" 'any(.[]; .id == $id and .selected == true)' "/opt/unity/editors/$version/modules.json" > /dev/null; then \
      echo "$serverModule already selected; skipping auto-install"; \
      exit 0; \
    fi; \
    timeout --kill-after=1m "$installTimeout" unity-hub install-modules --version "$version" --module "$serverModule" --childModules > "/var/log/install-module-$serverModule.log" 2>&1; \
    status=$?; \
    cat "/var/log/install-module-$serverModule.log"; \
    if [ "$status" -eq 124 ] || [ "$status" -eq 137 ]; then echo "Installing module $serverModule timed out after $installTimeout"; exit 1; fi; \
    ! grep -Eq 'Missing module|Completed with errors|Failed to execute the command due the following|^Error:' "/var/log/install-module-$serverModule.log";

# Let any user read the editor, so containers that run as a non-root user can compile.
# Some files ship readable by their owner only (such as Mono's class libraries).
# Only those are changed, so the layer stays small.
RUN find "/opt/unity/editors/$version" -xdev \( -type f ! -perm -o+r -o -type d ! -perm -o+rx \) -print0 \
  | xargs -0 --no-run-if-empty chmod a+rX

###########################
#  Semaphore EINTR shim   #
###########################

# crnlib (Crunch texture compression, inside the editor) aborts with
# "semaphore: sem_wait() or sem_timedwait() failed" when a signal interrupts a semaphore wait.
# This preloaded shim retries those waits for the editor's own code.
# https://github.com/game-ci/docker/issues/243
FROM $baseImage AS sem-eintr-retry

COPY <<'EOF' /src/sem_eintr_retry.c
// LD_PRELOAD shim: retries sem_wait and sem_timedwait when a signal handler interrupts
// them (EINTR), for calls made from the Unity editor executable itself.
//
// crnlib (Crunch texture compression, linked into the Unity editor) treats EINTR from
// these calls as fatal, so any signal delivered to a waiting thread aborts the import with
// "semaphore: sem_wait() or sem_timedwait() failed".
//
// Scope, so that nothing else changes behaviour:
// - Only processes whose executable is named SEM_EINTR_RETRY_EXECUTABLE (default "Unity").
// - Only calls from that executable's own code; shared libraries such as the Mono runtime
//   may rely on EINTR to interrupt a wait on purpose.
//
// SEM_EINTR_RETRY_LOG=1 logs each retry to stderr.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <link.h>
#include <semaphore.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef int (*sem_wait_fn)(sem_t *);
typedef int (*sem_timedwait_fn)(sem_t *, const struct timespec *);

static sem_wait_fn real_sem_wait;
static sem_timedwait_fn real_sem_timedwait;
static uintptr_t target_code_start;
static uintptr_t target_code_end;
static int log_retries;

static int is_target_executable(void) {
  const char *target_name = getenv("SEM_EINTR_RETRY_EXECUTABLE");
  if (!target_name || !*target_name) target_name = "Unity";

  char executable_path[4096];
  ssize_t length = readlink("/proc/self/exe", executable_path, sizeof executable_path - 1);
  if (length <= 0) return 0;
  executable_path[length] = '\0';

  const char *executable_name = strrchr(executable_path, '/');
  executable_name = executable_name ? executable_name + 1 : executable_path;
  return strcmp(executable_name, target_name) == 0;
}

static int record_main_executable_range(struct dl_phdr_info *info, size_t size, void *data) {
  (void)size;
  (void)data;
  // The first object reported is the main executable.
  for (int i = 0; i < info->dlpi_phnum; i++) {
    const ElfW(Phdr) *segment = &info->dlpi_phdr[i];
    if (segment->p_type != PT_LOAD) continue;
    uintptr_t start = info->dlpi_addr + segment->p_vaddr;
    uintptr_t end = start + segment->p_memsz;
    if (!target_code_start || start < target_code_start) target_code_start = start;
    if (end > target_code_end) target_code_end = end;
  }
  return 1;
}

static void *resolve_next(const char *name) {
  void *symbol = dlsym(RTLD_NEXT, name);
  if (!symbol) {
    const char *reason = dlerror();
    fprintf(stderr, "[sem_eintr_retry] could not resolve %s: %s\n", name, reason ? reason : "not found");
    abort();
  }
  return symbol;
}

// Resolved on first use too: another library's constructor may wait on a semaphore
// before this library's constructor has run.
static sem_wait_fn next_sem_wait(void) {
  sem_wait_fn next = __atomic_load_n(&real_sem_wait, __ATOMIC_ACQUIRE);
  if (!next) {
    next = (sem_wait_fn)resolve_next("sem_wait");
    __atomic_store_n(&real_sem_wait, next, __ATOMIC_RELEASE);
  }
  return next;
}

static sem_timedwait_fn next_sem_timedwait(void) {
  sem_timedwait_fn next = __atomic_load_n(&real_sem_timedwait, __ATOMIC_ACQUIRE);
  if (!next) {
    next = (sem_timedwait_fn)resolve_next("sem_timedwait");
    __atomic_store_n(&real_sem_timedwait, next, __ATOMIC_RELEASE);
  }
  return next;
}

__attribute__((constructor)) static void initialise(void) {
  next_sem_wait();
  next_sem_timedwait();
  const char *log_setting = getenv("SEM_EINTR_RETRY_LOG");
  log_retries = log_setting && strcmp(log_setting, "1") == 0;
  if (is_target_executable()) {
    dl_iterate_phdr(record_main_executable_range, 0);
    if (log_retries) fprintf(stderr, "[sem_eintr_retry] active for pid %d\n", (int)getpid());
  }
}

static int should_retry(const void *return_address) {
  uintptr_t address = (uintptr_t)return_address;
  return address >= target_code_start && address < target_code_end;
}

static void note_retry(const char *function_name) {
  if (log_retries) fprintf(stderr, "[sem_eintr_retry] %s interrupted by a signal; retrying\n", function_name);
}

int sem_wait(sem_t *semaphore) {
  const int retry = should_retry(__builtin_return_address(0));
  for (;;) {
    int status = next_sem_wait()(semaphore);
    if (status == 0 || errno != EINTR || !retry) return status;
    note_retry("sem_wait");
  }
}

int sem_timedwait(sem_t *semaphore, const struct timespec *absolute_deadline) {
  const int retry = should_retry(__builtin_return_address(0));
  for (;;) {
    int status = next_sem_timedwait()(semaphore, absolute_deadline);
    if (status == 0 || errno != EINTR || !retry) return status;
    note_retry("sem_timedwait");
  }
}
EOF

RUN apt-get -q update \
  && apt-get -q install -y --no-install-recommends gcc libc6-dev \
  && gcc -shared -fPIC -O2 -Wall -Wextra -Werror -o /libsem_eintr_retry.so /src/sem_eintr_retry.c -ldl

###########################
#          Editor         #
###########################

FROM $baseImage

# Always put "Editor" and "modules.json" directly in $UNITY_PATH
ARG version
ARG module
COPY --from=builder /opt/unity/editors/$version/ "$UNITY_PATH/"

# Add a file containing the version for this build
RUN echo $version > "$UNITY_PATH/version"

# Retry semaphore waits interrupted by signals; see the "Semaphore EINTR shim" stage
COPY --from=sem-eintr-retry /libsem_eintr_retry.so /usr/lib/game-ci/libsem_eintr_retry.so

###########################
#  bee_backend exit hang  #
###########################

# Before 2022.2, the editor starts bee_backend with --stdin-canary: a thread blocks reading stdin
# while the main thread exits. Since glibc 2.38 (Ubuntu 24.04), exit() waits for that thread's
# stdin lock, so script compilation hangs forever (https://sourceware.org/bugzilla/show_bug.cgi?id=31841).
# The canary only lets the editor cancel a build from its progress bar, which batch mode never does,
# so run bee_backend without it. 2022.2 and later talk to bee_backend over a socket (--ipc) instead.
RUN if echo "$version" | grep -qP '^(20(1[0-9]|2[01])\.|2022\.1\.)'; then \
      bee="$UNITY_PATH/Editor/Data/bee_backend" \
      && mv "$bee" "$bee-real" \
      && printf '%s\n' \
        '#!/bin/bash' \
        '# Runs bee_backend without --stdin-canary; see the editor Dockerfile (game-ci/docker).' \
        'args=()' \
        'for arg in "$@"; do [ "$arg" = --stdin-canary ] || args+=("$arg"); done' \
        'exec "$0-real" "${args[@]}"' \
        > "$bee" \
      && chmod 755 "$bee"; \
    fi


###########################
#  Alias to unity-editor  #
###########################

RUN /bin/echo -e '#!/bin/bash\n\
\n\
if [ -d /usr/bin/unity-editor.d ] ; then\n\
  for i in /usr/bin/unity-editor.d/*.sh; do\n\
    if [ -r $i ]; then\n\
      . $i\n\
    fi\n\
  done\n\
fi\n\
\n\
if [ "${SEM_EINTR_RETRY:-true}" != false ] ; then\n\
  export LD_PRELOAD="/usr/lib/game-ci/libsem_eintr_retry.so${LD_PRELOAD:+:$LD_PRELOAD}"\n\
fi\n\
\n\
xvfb-run -ae /dev/stdout "$UNITY_PATH/Editor/Unity" -batchmode "$@"' > /usr/bin/unity-editor \
  && chmod 755 /usr/bin/unity-editor \
  && mkdir /usr/bin/unity-editor.d \
  && echo > ~/.bashrc # start from empty to keep "Validate Android Utils" CI step happy.

#=======================================================================================
# [2019.3.[0-5]-linux-il2cpp] https://github.com/game-ci/docker/issues/76
#=======================================================================================
RUN echo "$version-$module" | grep -q -v '^2019.3.[0-5]f.*linux-il2cpp' \
  && exit 0 \
  || echo 'export IL2CPP_ADDITIONAL_ARGS=--tool-chain-path=/' >> /usr/bin/unity-editor.d/linux-il2cpp-2019.3.5.and.older.sh

#=======================================================================================
# [2019.3.6+/2019.4.0-linux-il2cpp] https://forum.unity.com/threads/unity-2019-3-linux-il2cpp-player-can-only-be-built-with-linux-error.822210/#post-5633977
#=======================================================================================
RUN echo "$version-$module" | grep -q -v '^\(2019.3.[6-9]f\|2019.3.1[0-9]f\|2019.4.0\).*linux-il2cpp' \
  && exit 0 \
  || echo 'export IL2CPP_ADDITIONAL_ARGS="--sysroot-path=/ --tool-chain-path=/"' >> /usr/bin/unity-editor.d/linux-il2cpp-2019.3-4.sh

#=======================================================================================
# [2020.x/2020.2.0/2020.2.1-webgl] Support GZip compression: https://github.com/game-ci/docker/issues/75
#=======================================================================================
RUN echo "$version-$module" | grep -q -v '^\(2020.1\|2020.2.0f\|2020.2.1f\).*-webgl' \
  && exit 0 \
  || : \
  && wget https://old-releases.ubuntu.com/ubuntu/pool/main/g/gzip/gzip_1.6-5ubuntu2_amd64.deb \
  && dpkg -i gzip_1.6-5ubuntu2_amd64.deb \
  && rm gzip_1.6-5ubuntu2_amd64.deb \
  && echo 'export GZIP=-f' >> /usr/bin/unity-editor.d/webgl-2020.1-2.sh


###########################
#       Extra steps       #
###########################

#=======================================================================================
# [2018.x-android] Install 'Android SDK 26.1.1' and 'Android NDK 16.1.4479499'
#=======================================================================================
RUN echo "$version-$module" | grep -q -v '^2018\.[34].*android' \
  && exit 0 \
  || : \
  # Versions
  && export ANDROID_BUILD_TOOLS_VERSION=28.0.3 \
  && export ANDROID_NDK_VERSION=16.1.4479499 \
  \
  # Environment Variables
  && export ANDROID_INSTALL_LOCATION=${UNITY_PATH}/Editor/Data/PlaybackEngines/AndroidPlayer \
  && export ANDROID_SDK_ROOT=${ANDROID_INSTALL_LOCATION}/SDK \
  && export ANDROID_HOME=${ANDROID_SDK_ROOT} \
  && export ANDROID_NDK_HOME=${ANDROID_SDK_ROOT}/ndk/${ANDROID_NDK_VERSION} \
  && export JAVA_HOME=${UNITY_PATH}/Editor/Data/PlaybackEngines/AndroidPlayer/Tools/OpenJDK/Linux \
  && export PATH=$JAVA_HOME/bin:${ANDROID_SDK_ROOT}/tools:${ANDROID_SDK_ROOT}/tools/bin:${ANDROID_SDK_ROOT}/platform-tools:${PATH} \
  \
  # Download Android SDK (commandline tools) 26.1.1
  && mkdir -p ${ANDROID_SDK_ROOT} \
  && chmod -R 777 ${ANDROID_INSTALL_LOCATION} \
  && wget -q https://dl.google.com/android/repository/sdk-tools-linux-4333796.zip -O /tmp/android-sdk.zip \
  && unzip -q /tmp/android-sdk.zip -d ${ANDROID_SDK_ROOT} \
  \
  # Install platform-tools, NDK 16.1.4479499 and build-tools 28.0.3
  && yes | sdkmanager \
    "platform-tools" \
    "ndk;${ANDROID_NDK_VERSION}" \
    "build-tools;${ANDROID_BUILD_TOOLS_VERSION}" \
    > /dev/null \
  \
  # Accept licenses
  && yes | "${ANDROID_HOME}/tools/bin/sdkmanager" --licenses \
  \
  # Update alias 'unity-editor'
  && { \
    echo "export ANDROID_SDK_ROOT=${ANDROID_SDK_ROOT}"; \
    echo "export ANDROID_HOME=${ANDROID_HOME}"; \
    echo "export ANDROID_NDK_HOME=${ANDROID_NDK_HOME}"; \
    echo "export JAVA_HOME=${JAVA_HOME}"; \
    echo "export PATH=${PATH}"; \
  } > /usr/bin/unity-editor.d/android-2018.3-4.sh \
  # Update '~/.bashrc' to enable using variables when logging in
  && echo ". /usr/bin/unity-editor.d/android-2018.3-4.sh" >> ~/.bashrc

#=======================================================================================
# [2019.x/2020.x/2021.x/2022.x-android] Setup Android SDK and NDK Variables
#=======================================================================================
RUN echo "$version-$module" | grep -q -vP '^20(?!18).*android' \
  && exit 0 \
  || : \
  # Environment Variables
  && export RAW_ANDROID_SDK_ROOT=$(jq -cr '(.[] | select(.id | contains("android-sdk-platform-tools"))).destination' $UNITY_PATH/modules.json) \
  # We need to replace some characters common to paths that will break the sed expression when expanded
  && export ESCAPED_UNITY_PATH=$(printf '%s' "$UNITY_PATH" | sed 's/[#\/]/\\\0/g') \
  && export ANDROID_SDK_ROOT=$(echo $RAW_ANDROID_SDK_ROOT | sed -e "s/{UNITY_PATH}/$ESCAPED_UNITY_PATH/g") \
  && export ANDROID_HOME=${ANDROID_SDK_ROOT} \
  && export RAW_ANDROID_NDK_ROOT=$(jq -cr '(.[] | select(.id | contains("android-ndk"))).destination' $UNITY_PATH/modules.json) \
  && export ANDROID_NDK_HOME=$(echo $RAW_ANDROID_NDK_ROOT | sed -e "s/{UNITY_PATH}/$ESCAPED_UNITY_PATH/g") \
  && export RAW_JAVA_HOME=$(jq -cr '(.[] | select(.id | contains("android-open-jdk"))).destination' $UNITY_PATH/modules.json) \
  && export ESCAPED_JAVA_HOME=$(echo $RAW_JAVA_HOME | sed -e "s/{UNITY_PATH}/$ESCAPED_UNITY_PATH/g") \
  # Unity 2019.x doesn't have the jdk in the modules, so put in a fallback. sdkmanager will fail if invalid
  && export JAVA_HOME=${ESCAPED_JAVA_HOME:-$UNITY_PATH/Editor/Data/PlaybackEngines/AndroidPlayer/Tools/OpenJDK/Linux} \
  && export PATH=$JAVA_HOME/bin:${ANDROID_SDK_ROOT}/tools:${ANDROID_SDK_ROOT}/tools/bin:${ANDROID_SDK_ROOT}/platform-tools:${PATH} \
  \
  # Update alias 'unity-editor'
  && { \
    echo "export ANDROID_SDK_ROOT=${ANDROID_SDK_ROOT}"; \
    echo "export ANDROID_HOME=${ANDROID_HOME}"; \
    echo "export ANDROID_NDK_HOME=${ANDROID_NDK_HOME}"; \
    echo "export JAVA_HOME=${JAVA_HOME}"; \
    echo "export PATH=${PATH}"; \
  } > /usr/bin/unity-editor.d/android-2019+.sh \
  # Update '~/.bashrc' to enable using variables when logging in
  && echo ". /usr/bin/unity-editor.d/android-2019+.sh" >> ~/.bashrc

#=======================================================================================
# [2021.x/2022.x/6000+-android] Set CMDLINE Tools Path
#=======================================================================================
RUN echo "$version-$module" | grep -q -vP '^(202[1-9]|[6-9][0-9]{3}|[1-9][0-9]{4,}).*android' \
  && exit 0 \
  || : \
  && . ~/.bashrc \
  && export ESCAPED_UNITY_PATH=$(printf '%s' "$UNITY_PATH" | sed 's/[#\/]/\\\0/g') \
  && export RAW_ANDROID_SDK_ROOT=$(jq -cr '(.[] | select(.id | contains("android-sdk-platform-tools")) | .destination) // (.[] | select(.id | contains("android-sdk-ndk-tools")) | .destination)' $UNITY_PATH/modules.json) \
  && export ANDROID_SDK_ROOT=$(echo $RAW_ANDROID_SDK_ROOT | sed -e "s/{UNITY_PATH}/$ESCAPED_UNITY_PATH/g") \
  && export ANDROID_HOME=${ANDROID_SDK_ROOT} \
  && export RAW_ANDROID_NDK_ROOT=$(jq -cr '(.[] | select(.id | contains("android-ndk"))).destination' $UNITY_PATH/modules.json) \
  && export ANDROID_NDK_HOME=$(echo $RAW_ANDROID_NDK_ROOT | sed -e "s/{UNITY_PATH}/$ESCAPED_UNITY_PATH/g") \
  && export RAW_CMDLINE_TOOLS_PATH=$(jq -cr '(.[] | select(.id | contains("android-sdk-command-line-tools"))).renameTo' $UNITY_PATH/modules.json) \
  && export ESCAPED_CMDLINE_TOOLS_PATH=$(echo $RAW_CMDLINE_TOOLS_PATH | sed -e "s/{UNITY_PATH}/$ESCAPED_UNITY_PATH/g") \
  # Fallback because some Unity versions don't have command line tools in modules.json and sdkmanager fails if invalid
  && export ANDROID_CMDLINE_TOOLS_PATH=${ESCAPED_CMDLINE_TOOLS_PATH:-$UNITY_PATH/Editor/Data/PlaybackEngines/AndroidPlayer/SDK/tools} \
  && export RAW_JAVA_HOME=$(jq -cr '(.[] | select(.id | contains("android-open-jdk"))).destination' $UNITY_PATH/modules.json) \
  && export JAVA_HOME=$(echo $RAW_JAVA_HOME | sed -e "s/{UNITY_PATH}/$ESCAPED_UNITY_PATH/g") \
  # Prefer cmdline tools over legacy tools
  && export PATH=${JAVA_HOME}/bin:${ANDROID_CMDLINE_TOOLS_PATH}/bin:${PATH} \
  && { \
    echo "export ANDROID_SDK_ROOT=${ANDROID_SDK_ROOT}"; \
    echo "export ANDROID_HOME=${ANDROID_HOME}"; \
    echo "export ANDROID_NDK_HOME=${ANDROID_NDK_HOME}"; \
    echo "export JAVA_HOME=${JAVA_HOME}"; \
    echo "export ANDROID_CMDLINE_TOOLS_PATH=${ANDROID_CMDLINE_TOOLS_PATH}"; \
    echo "export PATH=${PATH}"; \
  } > /usr/bin/unity-editor.d/android-2019+.sh \
  # Update '~/.bashrc' to enable using variables when logging in
  && echo ". /usr/bin/unity-editor.d/android-2019+.sh" >> ~/.bashrc

#=======================================================================================
# [2022.1.x-android] Replace OpenJDK 11 with the OpenJDK 8 that the 2022.1 Android module requires
# Unity's release metadata installs OpenJDK 11 for every 2022.1 release, but its Android
# module only accepts JDK 8, so builds fail with "JDK not found".
#=======================================================================================
ARG openJdk8Url="https://download.unity3d.com/download_unity/open-jdk/open-jdk-linux-x64/jdk8u172-b11_4be8440cc514099cfe1b50cbc74128f6955cd90fd5afe15ea7be60f832de67b4.zip"
ARG openJdk8Sha256="4be8440cc514099cfe1b50cbc74128f6955cd90fd5afe15ea7be60f832de67b4"
RUN echo "$version-$module" | grep -q -vP '^2022\.1\..*android' \
  && exit 0 \
  || : \
  && . ~/.bashrc \
  && wget -q "$openJdk8Url" -O /tmp/openjdk8.zip \
  && echo "$openJdk8Sha256  /tmp/openjdk8.zip" | sha256sum -c - \
  && rm -rf "${JAVA_HOME:?}" \
  && unzip -q /tmp/openjdk8.zip -d "${JAVA_HOME}" \
  && rm /tmp/openjdk8.zip \
  && "${JAVA_HOME}/bin/java" -version 2>&1 | tee /dev/stderr | grep -q 'version "1\.8\..*' \
  && "${JAVA_HOME}/bin/javac" -version

#=======================================================================================
# [2022.x/2023.x/6000+-android] Check that the OpenJDK matches the editor
# Unity requires OpenJDK 8 for 2022.1, 11 for 2022.2 to 2023.3.0b6 and 17 for 2023.3.0b7 and later:
# https://docs.unity.com/en-us/engine/6000.0/manual/platform-specific/android/getting-started/sdksetup/supported-dependency-versions
# A mismatch means the Hub installed modules from the wrong release metadata,
# which also gets the NDK and SDK tools wrong (https://github.com/game-ci/docker/issues/312).
#=======================================================================================
RUN echo "$version-$module" | grep -q -vP '^(202[2-9]|[6-9][0-9]{3}|[1-9][0-9]{4,}).*android' \
  && exit 0 \
  || : \
  && . ~/.bashrc \
  && case "$version" in \
    2022.1.*) expectedJavaVersion='1\.8' ;; \
    2023.3.0a*|2023.3.0b[1-6]) expectedJavaVersion='11' ;; \
    2023.3.*) expectedJavaVersion='17' ;; \
    2022.*|2023.*) expectedJavaVersion='11' ;; \
    *) expectedJavaVersion='17' ;; \
  esac \
  && javaVersion=$("${JAVA_HOME}/bin/java" -version 2>&1 | head -n 1) \
  && echo "OpenJDK: $javaVersion" \
  && if ! echo "$javaVersion" | grep -qP "version \"${expectedJavaVersion}[.\"]"; then \
    echo "Unity $version requires OpenJDK $expectedJavaVersion, but the Hub installed: $javaVersion"; \
    exit 1; \
  fi \
  && "${JAVA_HOME}/bin/javac" -version

#=======================================================================================
# [2019.x/2020.x-android] Accept Android SDK licenses via old sdkmanager
#=======================================================================================
RUN echo "$version-$module" | grep -q -vP '^(20(19|20)).*android' \
  && exit 0 \
  || : \
  && . ~/.bashrc \
  && yes | "${ANDROID_HOME}/tools/bin/sdkmanager" --licenses

#=======================================================================================
# [2021.x/2022.x/6000+-android] Accept Android SDK licenses via new cmdline-tools sdkmanager
#=======================================================================================
RUN echo "$version-$module" | grep -q -vP '^(202[1-9]|[6-9][0-9]{3}|[1-9][0-9]{4,}).*android' \
  && exit 0 \
  || : \
  && . ~/.bashrc \
  && yes | "${ANDROID_CMDLINE_TOOLS_PATH}/bin/sdkmanager" --licenses

#=======================================================================================
# [6000+-android] Install platform-tools if missing
#=======================================================================================
RUN echo "$version-$module" | grep -q -vP '^([6-9][0-9]{3}|[1-9][0-9]{4,}).*android' \
  && exit 0 \
  || : \
  && . ~/.bashrc \
  && if [ ! -d "${ANDROID_HOME}/platform-tools" ]; then \
    echo "Installing platform-tools..."; \
    "${ANDROID_CMDLINE_TOOLS_PATH}/bin/sdkmanager" "platform-tools"; \
  else \
    echo "platform-tools already exists at ${ANDROID_HOME}/platform-tools"; \
  fi

#=======================================================================================
# [2022.x-android] Fix for symlink issue on Android 2022.2+
#=======================================================================================
RUN echo "$version-$module" | grep -q -vP '^(2022.[2-9]|202[3-9]|20[3-9]).*android' \
  && exit 0 \
  || : \
  && . ~/.bashrc \
  && cd "${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64/bin" \
  # Symlink any file less than 64 bytes to the file name within the file. We assume there are no real files that small
  && for f in $(find . -type f -size -64c); do target=$(cat $f) && echo "Making symlink $f -> $target" && rm $f && ln -s $target $f ; done

#=======================================================================================
# [webgl] Support audio using ffmpeg (~99MB)
#=======================================================================================
RUN echo "$module" | grep -q -v 'webgl' \
  && exit 0 \
  || : \
  && apt-get update \
  && apt-get -q install -y --no-install-recommends --allow-downgrades \
    ffmpeg \
  && apt-get clean \
  && rm -rf /var/lib/apt/lists/*

#=======================================================================================
# [webgl, il2cpp] build-essential clang
#=======================================================================================
RUN echo "$module" | grep -q -v '\(webgl\|linux-il2cpp\)' \
  && exit 0 \
  || : \
  && apt-get -q update \
  && apt-get -q install -y --no-install-recommends --allow-downgrades \
    build-essential \
    clang \
  && apt-get clean \
  && rm -rf /var/lib/apt/lists/*

#=======================================================================================
# [2019.x] libnotify4 libunwind-dev libssl1.0.0
#=======================================================================================
RUN echo "$version" | grep -q -v '^2019.' \
  && exit 0 \
  || : \
  && apt-get -q update \
  && apt-get -q install -y --no-install-recommends --allow-downgrades \
    libnotify4 \
    libunwind-dev \
  && apt-get clean \
  && rm -rf /var/lib/apt/lists/* \
  # Install libssl1.0.0
  && wget http://security.ubuntu.com/ubuntu/pool/main/o/openssl/libssl1.0.0_1.0.2g-1ubuntu4.20_amd64.deb \
  && dpkg -i libssl1.0.0_1.0.2g-1ubuntu4.20_amd64.deb \
  && rm libssl1.0.0_1.0.2g-1ubuntu4.20_amd64.deb

#=======================================================================================
# [2018.x/2019.x/2020.x/2021.1.x-webgl] python2
#=======================================================================================

RUN echo "$version-$module" | grep -q -v '^\(2018\|2019\|2020\|2021.1\).*webgl' \
  && exit 0 \
  || : \
  && apt-get -q update \
  && apt-get -q install -y --no-install-recommends --allow-downgrades \
    python-setuptools \
  && apt-get clean \
  && rm -rf /var/lib/apt/lists/* \
  && ln -s /usr/bin/python2 /usr/bin/python

#=======================================================================================
# [2018.x/2019.x/2020.1.x-webgl] support brotli compression for linux
#=======================================================================================
RUN echo "$version-$module" | grep -q -v '^\(2018\|2019\|2020.1\).*webgl' \
  && exit 0 \
  || : \
  && cp \
    $UNITY_PATH/Editor/Data/PlaybackEngines/WebGLSupport/BuildTools/Brotli/dist/Brotli-0.4.0-py2.7-linux-x86_64.egg \
    $UNITY_PATH/Editor/Data/PlaybackEngines/WebGLSupport/BuildTools/Brotli/dist/Brotli-0.4.0-py2.7-macosx-10.10-x86_64.egg

#=======================================================================================
# [2021.x/2022.x-mac-mono] x64arm64/x64ARM64 case issue https://github.com/game-ci/unity-builder/issues/320
#=======================================================================================
RUN echo "$version-$module" | grep -q -v '^202[12].*mac-mono' \
  && exit 0 \
  || : \
  && ln -s \
    $UNITY_PATH/Editor/Data/PlaybackEngines/MacStandaloneSupport/Variations/macos_x64arm64_player_nondevelopment_mono \
    $UNITY_PATH/Editor/Data/PlaybackEngines/MacStandaloneSupport/Variations/macos_x64ARM64_player_nondevelopment_mono \
  && ln -s \
    $UNITY_PATH/Editor/Data/PlaybackEngines/MacStandaloneSupport/Variations/macos_x64arm64_player_development_mono \
    $UNITY_PATH/Editor/Data/PlaybackEngines/MacStandaloneSupport/Variations/macos_x64ARM64_player_development_mono

#=======================================================================================
# [2021.x-linux-il2cpp] lld
#=======================================================================================
RUN echo "$version-$module" | grep -q -v '^2021.*linux-il2cpp' \
  && exit 0 \
  || : \
  && apt-get -q update \
  && apt-get -q install -y --no-install-recommends --allow-downgrades \
    lld \
  && apt-get clean \
  && rm -rf /var/lib/apt/lists/*
