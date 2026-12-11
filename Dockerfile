# ─────────────────────────────────────────────────────────────
# Multi-stage Dockerfile for Elixir Phoenix Applications
# Optimized for Debian Bullseye with native dependency support
# Supports lazy_html, lexbor, and other native dependencies
# ─────────────────────────────────────────────────────────────

# Build arguments
ARG ELIXIR_VERSION=1.18.4
ARG OTP_VERSION=28.0.4
ARG DEBIAN_VERSION=bullseye-20250908-slim
# Equal to .node-version; the node-deps stage refuses any other
ARG NODE_VERSION=26.15.0

ARG BUILDER_IMAGE="hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${DEBIAN_VERSION}"
ARG RUNNER_IMAGE="debian:${DEBIAN_VERSION}"
ARG NODE_IMAGE="node:${NODE_VERSION}-slim"

# ═════════════════════════════════════════════════════════════
# STAGE 1: Dependencies and Build Tools
# ═════════════════════════════════════════════════════════════
FROM ${BUILDER_IMAGE} as deps

# Install system dependencies for building native extensions
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    git \
    cmake \
    make \
    gcc \
    g++ \
    libc6-dev \
    libssl-dev \
    libncurses5-dev \
    zlib1g-dev \
    libxml2-dev \
    libxslt1-dev \
    libcurl4-openssl-dev \
    libpcre3-dev \
    python3 \
    python3-pip \
    ca-certificates \
    pkg-config \
    libjpeg-dev \
    libpng-dev \
    libtiff-dev \
    libwebp-dev \
    libheif-dev \
    liborc-0.4-dev \
    libvips-dev \
    libffi-dev \
    libglib2.0-dev \
    libexpat1-dev \
    libmagic-dev \
    autoconf \
    libtool \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# Set build environment
ENV MIX_ENV="prod"
ENV ERL_FLAGS="+JPperf true"

# Create app directory
WORKDIR /app

# Install hex and rebar
RUN mix local.hex --force && \
    mix local.rebar --force

# Copy dependency files
COPY mix.exs mix.lock ./

# Install dependencies
RUN mix deps.get --only $MIX_ENV
RUN mkdir config

# Copy config files needed for compilation
COPY config/config.exs config/${MIX_ENV}.exs config/
COPY config/runtime.exs config/

# Compile dependencies
RUN mix deps.compile

# ═════════════════════════════════════════════════════════════
# STAGE 1c: ExDoc documentation, served at /docs/api
# ═════════════════════════════════════════════════════════════
# ex_doc is a :dev dependency (mix.exs), so the docs are built in MIX_ENV=dev in a stage of
# their own, into the path mix.exs writes and SigWeb.Endpoint serves (priv/static/docs/api);
# the release stage copies them in. Only the HTML is built, as only the HTML is served. A
# failing build fails the image. test/sig_web/integration/docs_api_build_test.exs checks this.
FROM deps as docs

WORKDIR /app
ENV MIX_ENV="dev"

COPY mix.exs mix.lock ./
RUN mix deps.get
COPY config config
RUN mix deps.compile

COPY lib lib
COPY priv priv
COPY docs docs
COPY *.md ./
RUN mix docs --formatter html

# ═════════════════════════════════════════════════════════════
# STAGE 1b: JavaScript packages (Flowbite) from assets/yarn.lock
# ═════════════════════════════════════════════════════════════
FROM ${NODE_IMAGE} as node-deps

WORKDIR /app

COPY .node-version ./
# The node image must be the one .node-version pins (the tested build is the deployed build)
RUN test "v$(cat .node-version)" = "$(node --version)" \
    || { echo "node $(node --version) is not .node-version $(cat .node-version)"; exit 1; }
COPY assets/package.json assets/yarn.lock assets/
RUN cd assets && yarn install --frozen-lockfile --non-interactive

# ═════════════════════════════════════════════════════════════
# STAGE 2: Build Assets
# ═════════════════════════════════════════════════════════════
FROM deps as assets

# Copy assets and the JavaScript packages the tailwind and esbuild builds import
COPY assets assets
COPY --from=node-deps /app/assets/node_modules assets/node_modules
COPY priv priv

# Install and build assets
RUN mix assets.setup
RUN mix assets.deploy

# ═════════════════════════════════════════════════════════════
# STAGE 3: Build Application and Documentation
# ═════════════════════════════════════════════════════════════
FROM deps as builder

# Copy compiled assets from assets stage
COPY --from=assets /app/priv/static priv/static

# Copy source code
COPY lib lib
COPY config config
COPY docs docs
COPY test test
COPY scripts scripts

# Copy additional files needed for compilation and documentation
COPY .formatter.exs .
COPY .credo.exs .
COPY README.md .
COPY MVP.md .
COPY AGENTS.md .
COPY CLAUDE.md .

# Set MIX_ENV for documentation generation
ENV MIX_ENV="prod"

# What /docs serves (SigWeb.DocumentationController.sources/0), at its repository paths under
# priv/documentation, which mix release puts in the release (Application.app_dir/2 finds it)
COPY README.md MVP.md AGENTS.md CLAUDE.md priv/documentation/
COPY docs/adrs priv/documentation/docs/adrs

# The migrations Sig.Release.migrate runs from the release (Ecto reads them from the app's priv)
COPY priv/repo priv/repo

# Compile application
RUN mix compile

# The ExDoc HTML from the docs stage, served at /docs/api
COPY --from=docs /app/priv/static/docs/api priv/static/docs/api

# Build release
RUN mix release

# ═════════════════════════════════════════════════════════════
# STAGE 4: Runtime Image
# ═════════════════════════════════════════════════════════════
FROM ${RUNNER_IMAGE} as runtime

# Install runtime dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    libstdc++6 \
    openssl \
    libncurses5 \
    zlib1g \
    libxml2 \
    libxslt1.1 \
    curl \
    libpcre3 \
    ca-certificates \
    tzdata \
    libvips42 \
    libheif1 \
    libwebp6 \
    libjpeg62-turbo \
    libpng16-16 \
    libtiff5 \
    libffi6 \
    libglib2.0-0 \
    libexpat1 \
    libmagic1 \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# Create app user
RUN groupadd --gid 1000 app && \
    useradd --uid 1000 --gid app --shell /bin/bash --create-home app

# Create app directory
WORKDIR /app

# Set runtime environment
ENV MIX_ENV="prod"
ENV PHX_SERVER="true"
ENV ERL_FLAGS="+JPperf true"

# Copy release from builder stage
COPY --from=builder --chown=app:app /app/_build/prod/rel/sig ./

# Switch to app user
USER app

# Health check: readiness (database and application), 503 until the release can serve
HEALTHCHECK --interval=30s --timeout=10s --start-period=5s --retries=3 \
    CMD curl -f http://localhost:4000/health/ready || exit 1

# Expose port
EXPOSE 4000

# Start the application with Phoenix server
CMD ["./bin/server"]

# ═════════════════════════════════════════════════════════════
# STAGE 5: Development Image (Optional)
# ═════════════════════════════════════════════════════════════
FROM ${BUILDER_IMAGE} as development

# Install all development dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    git \
    cmake \
    make \
    gcc \
    g++ \
    libc6-dev \
    libssl-dev \
    libncurses5-dev \
    zlib1g-dev \
    libxml2-dev \
    libxslt1-dev \
    libcurl4-openssl-dev \
    libpcre3-dev \
    python3 \
    python3-pip \
    inotify-tools \
    postgresql-client \
    ca-certificates \
    pkg-config \
    libjpeg-dev \
    libpng-dev \
    libtiff-dev \
    libwebp-dev \
    libheif-dev \
    liborc-0.4-dev \
    libvips-dev \
    libffi-dev \
    libglib2.0-dev \
    libexpat1-dev \
    libmagic-dev \
    autoconf \
    libtool \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# Set development environment
ENV MIX_ENV="dev"
ENV ERL_FLAGS="+JPperf true"

# Create app directory
WORKDIR /app

# Install hex and rebar
RUN mix local.hex --force && \
    mix local.rebar --force

# Copy all files
COPY . .
COPY --from=node-deps /app/assets/node_modules assets/node_modules
COPY --from=node-deps /usr/local/bin/node /usr/local/bin/node

# Install all dependencies (including dev/test)
RUN mix deps.get

# Compile application
RUN mix compile

# Install assets
RUN mix assets.setup

# Expose ports for development
EXPOSE 4000 4001

# Default command for development
CMD ["mix", "phx.server"]

# ═════════════════════════════════════════════════════════════
# STAGE 6: CI/Test Image
# ═════════════════════════════════════════════════════════════
FROM ${BUILDER_IMAGE} as ci

# Install CI dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    git \
    cmake \
    make \
    gcc \
    g++ \
    libc6-dev \
    libssl-dev \
    libncurses5-dev \
    zlib1g-dev \
    libxml2-dev \
    libxslt1-dev \
    libcurl4-openssl-dev \
    libpcre3-dev \
    python3 \
    python3-pip \
    postgresql-client \
    curl \
    bash \
    ca-certificates \
    pkg-config \
    libjpeg-dev \
    libpng-dev \
    libtiff-dev \
    libwebp-dev \
    libheif-dev \
    liborc-0.4-dev \
    libvips-dev \
    libffi-dev \
    libglib2.0-dev \
    libexpat1-dev \
    libmagic-dev \
    autoconf \
    libtool \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# Set test environment
ENV MIX_ENV="test"
ENV ERL_FLAGS="+JPperf true"

# Create app directory
WORKDIR /app

# Install hex and rebar
RUN mix local.hex --force && \
    mix local.rebar --force

# Copy dependency files first for better caching
COPY mix.exs mix.lock ./
RUN mix deps.get

# Copy config
COPY config config

# Copy source and test files
COPY lib lib
COPY test test
COPY priv priv
COPY assets assets

# Copy configuration files
COPY .formatter.exs .credo.exs .sobelow-conf ./

# Compile dependencies and application
RUN mix deps.compile
RUN mix compile

# Setup assets for testing
RUN mix assets.setup

# Default command for CI
CMD ["mix", "test"]
