# The image of sig's self-hosted runner (ADR 0007): GitHub's own runner image, plus what a hosted
# ubuntu-latest runner has and sig's jobs expect: a C toolchain for build scripts, xz and zstd,
# rustup with the toolchain .tool-versions pins, so a job's toolchain step finds it installed, and
# the system libraries of Playwright's Chromium at the version e2e/package.json pins, so no job
# runs apt (a mirror mid-sync failed PR #24's Site job in `--with-deps`). Every job runs in a
# fresh container of this image (scripts/runner.sh serve), so nothing a job installs reaches
# the next one.
ARG RUNNER_VERSION=2.339.0
FROM ghcr.io/actions/actions-runner:${RUNNER_VERSION}

USER root
RUN apt-get update \
  && apt-get install -y --no-install-recommends build-essential pkg-config xz-utils zstd \
    ca-certificates python3-yaml \
  && rm -rf /var/lib/apt/lists/*
# Playwright needs a current Node to install its dependencies: the one .node-version pins, from
# nodejs.org, used for this step only (a job gets its own from actions/setup-node).
ARG PLAYWRIGHT_VERSION
ARG NODE_VERSION
RUN test -n "$PLAYWRIGHT_VERSION" && test -n "$NODE_VERSION" \
  && curl -fsSL "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-linux-x64.tar.xz" \
    | tar -xJ -C /tmp \
  && PATH="/tmp/node-v$NODE_VERSION-linux-x64/bin:$PATH" \
    npx -y "playwright@$PLAYWRIGHT_VERSION" install-deps chromium \
  && rm -rf "/tmp/node-v$NODE_VERSION-linux-x64" /root/.npm /var/lib/apt/lists/*

# What a job takes from GitHub's hosted image and this one must carry too: PyYAML reads the
# workflows in scripts/gates/ci-runs-once.py (PR #24's Gates job failed without it).
RUN python3 -c 'import yaml'

USER runner
ARG RUST_VERSION
RUN test -n "$RUST_VERSION" \
  && curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
    | sh -s -- -y --no-modify-path --profile minimal --default-toolchain "$RUST_VERSION" \
      --component rustfmt,clippy,llvm-tools-preview --target wasm32-unknown-unknown
ENV PATH=/home/runner/.cargo/bin:${PATH}
