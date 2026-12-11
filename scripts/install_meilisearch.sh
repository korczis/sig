#!/bin/bash

# MeiliSearch Installation Script for Sig OSINT Platform
# This script installs MeiliSearch v1.6+ with vector search support
# Supports multiple installation methods: systemd service, Docker, and direct binary

set -e

MEILISEARCH_VERSION="v1.6.2"
MEILISEARCH_USER="meilisearch"
MEILISEARCH_DIR="/var/lib/meilisearch"
MEILISEARCH_CONFIG_DIR="/etc/meilisearch"
MEILISEARCH_LOG_DIR="/var/log/meilisearch"
SYSTEMD_SERVICE_FILE="/etc/systemd/system/meilisearch.service"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        error "This script must be run as root"
        exit 1
    fi
}

detect_architecture() {
    ARCH=$(uname -m)
    case $ARCH in
        x86_64)
            MEILISEARCH_ARCH="x86_64"
            ;;
        aarch64|arm64)
            MEILISEARCH_ARCH="aarch64"
            ;;
        *)
            error "Unsupported architecture: $ARCH"
            exit 1
            ;;
    esac
    log "Detected architecture: $ARCH"
}

install_dependencies() {
    log "Installing system dependencies..."

    if command -v apt-get &> /dev/null; then
        apt-get update
        apt-get install -y curl wget systemctl
    elif command -v yum &> /dev/null; then
        yum update -y
        yum install -y curl wget systemd
    elif command -v dnf &> /dev/null; then
        dnf update -y
        dnf install -y curl wget systemd
    else
        warn "Could not detect package manager. Please install curl, wget, and systemd manually."
    fi
}

create_meilisearch_user() {
    if ! id "$MEILISEARCH_USER" &>/dev/null; then
        log "Creating MeiliSearch user..."
        useradd --system --home $MEILISEARCH_DIR --shell /bin/false $MEILISEARCH_USER
    else
        log "MeiliSearch user already exists"
    fi
}

create_directories() {
    log "Creating MeiliSearch directories..."
    mkdir -p $MEILISEARCH_DIR
    mkdir -p $MEILISEARCH_CONFIG_DIR
    mkdir -p $MEILISEARCH_LOG_DIR

    chown -R $MEILISEARCH_USER:$MEILISEARCH_USER $MEILISEARCH_DIR
    chown -R $MEILISEARCH_USER:$MEILISEARCH_USER $MEILISEARCH_LOG_DIR
}

install_meilisearch_binary() {
    log "Downloading MeiliSearch $MEILISEARCH_VERSION for $MEILISEARCH_ARCH..."

    DOWNLOAD_URL="https://github.com/meilisearch/meilisearch/releases/download/$MEILISEARCH_VERSION/meilisearch-linux-$MEILISEARCH_ARCH"

    curl -L "$DOWNLOAD_URL" -o /tmp/meilisearch

    if [[ ! -f /tmp/meilisearch ]]; then
        error "Failed to download MeiliSearch binary"
        exit 1
    fi

    chmod +x /tmp/meilisearch
    mv /tmp/meilisearch /usr/local/bin/meilisearch

    log "MeiliSearch binary installed to /usr/local/bin/meilisearch"

    # Verify installation
    INSTALLED_VERSION=$(/usr/local/bin/meilisearch --version | head -n1)
    log "Installed version: $INSTALLED_VERSION"
}

create_configuration() {
    log "Creating MeiliSearch configuration..."

    cat > $MEILISEARCH_CONFIG_DIR/meilisearch.toml << 'EOF'
# MeiliSearch Configuration for Sig OSINT Platform
# Vector search enabled for semantic OSINT capabilities

# Server settings
http_addr = "127.0.0.1:7700"
env = "production"

# Database settings
db_path = "/var/lib/meilisearch/data"

# Logging
log_level = "INFO"

# Import settings
http_payload_size_limit = "200MB"
max_index_size = "10GB"

# Search settings
max_sort_facet_values_per_facet = 1000

# Experimental features (required for vector search)
experimental_enable_vector_store = true
experimental_enable_metrics = true

# Security settings
# IMPORTANT: Set master key in production
# master_key = "your-secure-master-key-here"

# Memory settings
max_indexing_memory = "2GB"
max_indexing_threads = 4

# Snapshot settings
schedule_snapshot = true
snapshot_dir = "/var/lib/meilisearch/snapshots"

# Dump settings
dump_dir = "/var/lib/meilisearch/dumps"
EOF

    chown root:$MEILISEARCH_USER $MEILISEARCH_CONFIG_DIR/meilisearch.toml
    chmod 640 $MEILISEARCH_CONFIG_DIR/meilisearch.toml
}

create_systemd_service() {
    log "Creating systemd service..."

    cat > $SYSTEMD_SERVICE_FILE << EOF
[Unit]
Description=MeiliSearch
Documentation=https://docs.meilisearch.com/
After=network.target
Wants=network.target

[Service]
Type=simple
User=$MEILISEARCH_USER
Group=$MEILISEARCH_USER
ExecStart=/usr/local/bin/meilisearch --config-file-path $MEILISEARCH_CONFIG_DIR/meilisearch.toml
Restart=on-failure
RestartSec=1
TimeoutSec=3600

# Security settings
NoNewPrivileges=yes
LimitNOFILE=65536
PrivateTmp=true
PrivateDevices=true
ProtectHome=true
ProtectSystem=strict
ReadWritePaths=$MEILISEARCH_DIR $MEILISEARCH_LOG_DIR

# Environment
Environment=MEILI_HTTP_ADDR=127.0.0.1:7700
Environment=MEILI_DB_PATH=$MEILISEARCH_DIR/data
Environment=MEILI_LOG_LEVEL=INFO
Environment=MEILI_ENV=production
Environment=MEILI_EXPERIMENTAL_ENABLE_VECTOR_STORE=true

# Logging
StandardOutput=append:$MEILISEARCH_LOG_DIR/meilisearch.log
StandardError=append:$MEILISEARCH_LOG_DIR/meilisearch-error.log
SyslogIdentifier=meilisearch

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    log "Systemd service created"
}

setup_logrotate() {
    log "Setting up log rotation..."

    cat > /etc/logrotate.d/meilisearch << EOF
$MEILISEARCH_LOG_DIR/*.log {
    daily
    missingok
    rotate 14
    compress
    delaycompress
    notifempty
    copytruncate
    su $MEILISEARCH_USER $MEILISEARCH_USER
}
EOF
}

install_systemd() {
    log "Installing MeiliSearch as systemd service..."

    check_root
    detect_architecture
    install_dependencies
    create_meilisearch_user
    create_directories
    install_meilisearch_binary
    create_configuration
    create_systemd_service
    setup_logrotate

    log "Enabling and starting MeiliSearch service..."
    systemctl enable meilisearch
    systemctl start meilisearch

    # Wait for service to start
    sleep 3

    if systemctl is-active --quiet meilisearch; then
        log "✅ MeiliSearch service is running successfully!"
        log "Service status:"
        systemctl status meilisearch --no-pager -l

        log ""
        log "🔧 Configuration:"
        log "  Config file: $MEILISEARCH_CONFIG_DIR/meilisearch.toml"
        log "  Data directory: $MEILISEARCH_DIR"
        log "  Log directory: $MEILISEARCH_LOG_DIR"
        log "  Service status: systemctl status meilisearch"
        log "  Service logs: journalctl -fu meilisearch"

        log ""
        log "🌐 Access:"
        log "  HTTP API: http://127.0.0.1:7700"
        log "  Health check: curl http://127.0.0.1:7700/health"

        log ""
        log "⚠️  Security:"
        log "  Please set MEILI_MASTER_KEY in production!"
        log "  Edit $MEILISEARCH_CONFIG_DIR/meilisearch.toml"

    else
        error "Failed to start MeiliSearch service"
        log "Check logs: journalctl -fu meilisearch"
        exit 1
    fi
}

show_usage() {
    echo "Usage: $0 [method]"
    echo ""
    echo "Methods:"
    echo "  systemd    Install as systemd service (default)"
    echo "  docker     Show Docker installation instructions"
    echo "  compose    Generate docker-compose.yml"
    echo "  test       Test existing installation"
    echo "  uninstall  Remove MeiliSearch installation"
    echo "  help       Show this help message"
}

test_installation() {
    log "Testing MeiliSearch installation..."

    # Check if binary exists
    if ! command -v meilisearch &> /dev/null; then
        error "MeiliSearch binary not found"
        return 1
    fi

    # Check version
    VERSION=$(meilisearch --version)
    log "Version: $VERSION"

    # Check if service is running (if systemd)
    if systemctl is-active --quiet meilisearch 2>/dev/null; then
        log "✅ Systemd service is running"

        # Test HTTP endpoint
        if curl -s http://127.0.0.1:7700/health > /dev/null; then
            log "✅ HTTP API is responding"

            # Test vector search capability
            RESPONSE=$(curl -s http://127.0.0.1:7700/experimental-features)
            if echo "$RESPONSE" | grep -q "vectorStore"; then
                log "✅ Vector search is enabled"
            else
                warn "⚠️  Vector search may not be enabled"
            fi
        else
            error "❌ HTTP API is not responding"
        fi
    else
        warn "⚠️  Systemd service is not running"
    fi

    log "Test completed"
}

uninstall() {
    log "Uninstalling MeiliSearch..."
    check_root

    # Stop and disable service
    if systemctl is-active --quiet meilisearch 2>/dev/null; then
        systemctl stop meilisearch
        systemctl disable meilisearch
    fi

    # Remove files
    rm -f $SYSTEMD_SERVICE_FILE
    rm -f /usr/local/bin/meilisearch
    rm -rf $MEILISEARCH_CONFIG_DIR
    rm -f /etc/logrotate.d/meilisearch

    # Remove user and directories (optional)
    read -p "Remove MeiliSearch data directory and user? [y/N] " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        userdel $MEILISEARCH_USER 2>/dev/null || true
        rm -rf $MEILISEARCH_DIR
        rm -rf $MEILISEARCH_LOG_DIR
        log "✅ Complete uninstall finished"
    else
        log "✅ Service uninstalled (data preserved)"
    fi

    systemctl daemon-reload
}

show_docker_instructions() {
    log "Docker installation instructions:"
    echo ""
    echo "1. Pull MeiliSearch Docker image with vector search support:"
    echo "   docker pull getmeili/meilisearch:$MEILISEARCH_VERSION"
    echo ""
    echo "2. Run MeiliSearch container:"
    echo "   docker run -d \\"
    echo "     --name meilisearch \\"
    echo "     -p 7700:7700 \\"
    echo "     -v \$(pwd)/meili_data:/meili_data \\"
    echo "     -e MEILI_EXPERIMENTAL_ENABLE_VECTOR_STORE=true \\"
    echo "     -e MEILI_ENV=production \\"
    echo "     getmeili/meilisearch:$MEILISEARCH_VERSION"
    echo ""
    echo "3. Verify installation:"
    echo "   curl http://localhost:7700/health"
    echo ""
    log "For production, set MEILI_MASTER_KEY environment variable!"
}

generate_docker_compose() {
    log "Generating docker-compose.yml for MeiliSearch..."

    cat > docker-compose.yml << EOF
version: '3.8'

services:
  meilisearch:
    image: getmeili/meilisearch:$MEILISEARCH_VERSION
    container_name: sig-meilisearch
    restart: unless-stopped
    ports:
      - "7700:7700"
    environment:
      - MEILI_ENV=production
      - MEILI_EXPERIMENTAL_ENABLE_VECTOR_STORE=true
      - MEILI_EXPERIMENTAL_ENABLE_METRICS=true
      - MEILI_HTTP_PAYLOAD_SIZE_LIMIT=200MB
      - MEILI_LOG_LEVEL=INFO
      # - MEILI_MASTER_KEY=your-secure-master-key-here  # Uncomment and set in production
    volumes:
      - meilisearch_data:/meili_data
      - ./meilisearch-config:/meili_config:ro
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:7700/health"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 40s
    networks:
      - sig-network

  # Optional: Nginx proxy for SSL termination
  nginx:
    image: nginx:alpine
    container_name: sig-nginx
    restart: unless-stopped
    ports:
      - "443:443"
      - "80:80"
    volumes:
      - ./nginx.conf:/etc/nginx/conf.d/default.conf:ro
      - ./ssl:/etc/ssl:ro
    depends_on:
      - meilisearch
    networks:
      - sig-network

volumes:
  meilisearch_data:
    driver: local

networks:
  sig-network:
    driver: bridge
EOF

    # Create nginx config
    mkdir -p meilisearch-config
    cat > nginx.conf << 'EOF'
upstream meilisearch {
    server meilisearch:7700;
}

server {
    listen 80;
    server_name your-domain.com;  # Change this
    return 301 https://$server_name$request_uri;
}

server {
    listen 443 ssl http2;
    server_name your-domain.com;  # Change this

    # SSL configuration
    ssl_certificate /etc/ssl/cert.pem;
    ssl_certificate_key /etc/ssl/key.pem;
    ssl_session_cache shared:SSL:1m;
    ssl_session_timeout 5m;
    ssl_ciphers HIGH:!aNULL:!MD5;
    ssl_prefer_server_ciphers on;

    # MeiliSearch proxy
    location / {
        proxy_pass http://meilisearch;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;

        # Increase timeouts for large uploads
        proxy_connect_timeout 300s;
        proxy_send_timeout 300s;
        proxy_read_timeout 300s;
        client_max_body_size 200M;
    }
}
EOF

    log "✅ Generated docker-compose.yml and nginx.conf"
    log ""
    log "Usage:"
    log "  docker-compose up -d"
    log "  docker-compose logs -f meilisearch"
    log ""
    log "⚠️  Remember to:"
    log "  1. Set MEILI_MASTER_KEY in docker-compose.yml"
    log "  2. Configure SSL certificates for nginx"
    log "  3. Update server_name in nginx.conf"
}

# Main script logic
case "${1:-systemd}" in
    "systemd")
        install_systemd
        ;;
    "docker")
        show_docker_instructions
        ;;
    "compose")
        generate_docker_compose
        ;;
    "test")
        test_installation
        ;;
    "uninstall")
        uninstall
        ;;
    "help"|"--help"|"-h")
        show_usage
        ;;
    *)
        error "Unknown method: $1"
        show_usage
        exit 1
        ;;
esac