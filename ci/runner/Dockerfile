# The image of sig's self-hosted runner (ADRs 0007 and 0008): GitHub's own runner image, plus what
# a hosted ubuntu-latest runner has and sig's jobs expect: a C toolchain for build scripts, xz and
# zstd, rustup with the toolchain .tool-versions pins, so a job's toolchain step finds it
# installed, and the system libraries of Playwright's Chromium at the version e2e/package.json
# pins, so no job runs apt (a mirror mid-sync failed PR #24's Site job in `--with-deps`). It
# builds for the architecture of the Docker host it is built on, x86_64 or aarch64: the base image
# is multi-arch, and rustup and the Node.js download below follow `uname -m`. Every job runs in a
# fresh container of this image (scripts/runner.sh serve), so nothing a job installs reaches
# the next one. A job finds the Node and yarn the workflows pin and the pinned gitleaks here.
ARG RUNNER_VERSION=2.339.0
FROM ghcr.io/actions/actions-runner:${RUNNER_VERSION}

USER root
RUN apt-get update \
  && apt-get install -y --no-install-recommends build-essential pkg-config xz-utils zstd \
    ca-certificates python3-yaml librsvg2-bin fonts-dejavu-core \
  && rm -rf /var/lib/apt/lists/*
# The Node .node-version pins, from nodejs.org for the architecture the image is built on (x86_64
# or aarch64, ADR 0008), kept in /opt/node with the yarn the workflows pin: a job on this runner
# uses them and sets up no Node of its own (I026); a hosted runner still runs actions/setup-node.
# Playwright's install-deps runs with it, so no job runs apt.
ARG PLAYWRIGHT_VERSION
ARG NODE_VERSION
ARG YARN_VERSION
RUN test -n "$PLAYWRIGHT_VERSION" && test -n "$NODE_VERSION" && test -n "$YARN_VERSION" \
  && case "$(uname -m)" in x86_64) arch=x64 ;; aarch64) arch=arm64 ;; \
       *) echo "no Node.js build for $(uname -m)" >&2; exit 1 ;; esac \
  && mkdir -p /opt/node \
  && curl -fsSL "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-linux-$arch.tar.xz" \
    | tar -xJ -C /opt/node --strip-components=1 \
  && PATH="/opt/node/bin:$PATH" npx -y "playwright@$PLAYWRIGHT_VERSION" install-deps chromium \
  && PATH="/opt/node/bin:$PATH" npm install --global "yarn@$YARN_VERSION" \
  && chown -R runner:runner /opt/node \
  && rm -rf /root/.npm /var/lib/apt/lists/*
ENV PATH=/opt/node/bin:${PATH}

# gitleaks at the version and checksum the privacy job pins (ci.yml), one archive per
# architecture, so the job downloads nothing (I025: a DNS failure on the loaded host failed one).
# Its checksum proves the version; the binary is not run here, because on an arm64 kernel that
# does not emulate ID-register reads (the 4.9 of ADR 0008's host) it dies with SIGILL.
ARG GITLEAKS_VERSION
ARG GITLEAKS_SHA256_X64
ARG GITLEAKS_SHA256_ARM64
RUN test -n "$GITLEAKS_VERSION" \
  && case "$(uname -m)" in x86_64) arch=x64 sha="$GITLEAKS_SHA256_X64" ;; \
       aarch64) arch=arm64 sha="$GITLEAKS_SHA256_ARM64" ;; \
       *) echo "no gitleaks pin for $(uname -m)" >&2; exit 1 ;; esac \
  && test -n "$sha" \
  && archive="gitleaks_${GITLEAKS_VERSION}_linux_${arch}.tar.gz" \
  && curl -fsSL --retry 5 --retry-all-errors -o "/tmp/$archive" \
    "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/$archive" \
  && echo "$sha  /tmp/$archive" | sha256sum -c - \
  && tar -xzf "/tmp/$archive" -C /usr/local/bin gitleaks \
  && rm -f "/tmp/$archive"

# What a job takes from GitHub's hosted image and this one must carry too, checked here so a missing
# one fails the image build rather than a job: PyYAML reads the workflows (ci-runs-once.py),
# rsvg-convert renders the Open Graph cards (scripts/og.mjs), and the gates call the rest.
RUN python3 -c 'import yaml' \
  && for tool in rsvg-convert jq curl git tar xz zstd sha256sum python3 sudo node npm yarn \
       gitleaks; do \
       command -v "$tool" >/dev/null || { echo "image lacks $tool" >&2; exit 1; }; \
     done \
  && rsvg-convert --version \
  && test "$(node --version)" = "v$NODE_VERSION" \
  && test "$(yarn --version)" = "$YARN_VERSION"

USER runner
ARG RUST_VERSION
RUN test -n "$RUST_VERSION" \
  && curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
    | sh -s -- -y --no-modify-path --profile minimal --default-toolchain "$RUST_VERSION" \
      --component rustfmt,clippy,llvm-tools-preview --target wasm32-unknown-unknown
ENV PATH=/home/runner/.cargo/bin:${PATH}
