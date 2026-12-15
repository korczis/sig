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
    ca-certificates \
  && rm -rf /var/lib/apt/lists/*
ARG PLAYWRIGHT_VERSION
RUN test -n "$PLAYWRIGHT_VERSION" \
  && apt-get update && apt-get install -y --no-install-recommends nodejs npm \
  && npx -y "playwright@$PLAYWRIGHT_VERSION" install-deps chromium \
  && apt-get purge -y nodejs npm && apt-get autoremove -y \
  && rm -rf /var/lib/apt/lists/* /root/.npm

USER runner
ARG RUST_VERSION
RUN test -n "$RUST_VERSION" \
  && curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
    | sh -s -- -y --no-modify-path --profile minimal --default-toolchain "$RUST_VERSION" \
      --component rustfmt,clippy,llvm-tools-preview --target wasm32-unknown-unknown
ENV PATH=/home/runner/.cargo/bin:${PATH}
