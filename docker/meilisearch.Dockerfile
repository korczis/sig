# MeiliSearch with Vector Search Support for Sig OSINT Platform
# Based on official MeiliSearch image with additional configuration

FROM getmeili/meilisearch:v1.6.2

LABEL maintainer="Sig OSINT Platform"
LABEL description="MeiliSearch with vector search capabilities for OSINT semantic search"
LABEL version="1.6.2"

# Install additional tools for health checks and initialization
USER root
RUN apt-get update && apt-get install -y \
    curl \
    jq \
    && rm -rf /var/lib/apt/lists/*

# Create directories for configuration and scripts
RUN mkdir -p /opt/meilisearch/config \
    && mkdir -p /opt/meilisearch/scripts \
    && mkdir -p /opt/meilisearch/init

# Copy configuration files
COPY config/meilisearch.toml /opt/meilisearch/config/
COPY scripts/init-indexes.sh /opt/meilisearch/scripts/
COPY scripts/health-check.sh /opt/meilisearch/scripts/

# Make scripts executable
RUN chmod +x /opt/meilisearch/scripts/*.sh

# Switch back to meilisearch user
USER meilisearch

# Set environment variables for vector search
ENV MEILI_ENV=production
ENV MEILI_EXPERIMENTAL_ENABLE_VECTOR_STORE=true
ENV MEILI_EXPERIMENTAL_ENABLE_METRICS=true
ENV MEILI_HTTP_PAYLOAD_SIZE_LIMIT=200MB
ENV MEILI_LOG_LEVEL=INFO
ENV MEILI_MAX_INDEXING_MEMORY=2GB
ENV MEILI_MAX_INDEXING_THREADS=4

# Health check
HEALTHCHECK --interval=30s --timeout=10s --start-period=40s --retries=3 \
    CMD /opt/meilisearch/scripts/health-check.sh

# Expose port
EXPOSE 7700

# Volume for persistent data
VOLUME ["/meili_data"]

# Default command with configuration file
CMD ["meilisearch", "--config-file-path", "/opt/meilisearch/config/meilisearch.toml"]