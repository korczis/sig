#!/bin/bash
# Database health check script for debugging CI/CD issues

set -e

echo "🔍 Database Health Check Script"
echo "================================"

# Configuration
DB_HOST="${DATABASE_HOST:-localhost}"
DB_PORT="${DATABASE_PORT:-5432}"
DB_USER="${DATABASE_USER:-postgres}"
DB_NAME="${DATABASE_NAME:-sig_test}"

echo "📋 Configuration:"
echo "  Host: $DB_HOST"
echo "  Port: $DB_PORT"
echo "  User: $DB_USER"
echo "  Database: $DB_NAME"
echo ""

# Check if PostgreSQL client tools are available
echo "🛠️  Checking PostgreSQL client tools..."
if ! command -v pg_isready &> /dev/null; then
    echo "❌ pg_isready not found. Installing postgresql-client..."
    apk add --no-cache postgresql-client || {
        echo "❌ Failed to install postgresql-client"
        exit 1
    }
fi
echo "✅ PostgreSQL client tools available"

# Check if PostgreSQL service is ready
echo ""
echo "⏳ Checking PostgreSQL service readiness..."
MAX_ATTEMPTS=30
ATTEMPT=0

while [ $ATTEMPT -lt $MAX_ATTEMPTS ]; do
    if pg_isready -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -t 5; then
        echo "✅ PostgreSQL service is ready!"
        break
    else
        ATTEMPT=$((ATTEMPT + 1))
        echo "⏳ Attempt $ATTEMPT/$MAX_ATTEMPTS - PostgreSQL not ready yet..."
        sleep 2
    fi
done

if [ $ATTEMPT -eq $MAX_ATTEMPTS ]; then
    echo "❌ PostgreSQL service failed to become ready after $MAX_ATTEMPTS attempts"
    exit 1
fi

# Test database connection
echo ""
echo "🔌 Testing database connection..."
if psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d postgres -c "SELECT version();" > /dev/null 2>&1; then
    echo "✅ Database connection successful!"

    # Show PostgreSQL version
    echo ""
    echo "📊 PostgreSQL Information:"
    psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d postgres -t -c "SELECT version();" | sed 's/^[ \t]*//'
else
    echo "❌ Database connection failed!"
    exit 1
fi

# Check if target database exists
echo ""
echo "🗄️  Checking target database '$DB_NAME'..."
if psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d postgres -t -c "SELECT 1 FROM pg_database WHERE datname='$DB_NAME';" | grep -q 1; then
    echo "✅ Database '$DB_NAME' exists"

    # Show database info
    echo ""
    echo "📋 Database '$DB_NAME' Information:"
    psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -c "
        SELECT
            pg_size_pretty(pg_database_size('$DB_NAME')) as size,
            (SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public') as table_count;
    " 2>/dev/null || echo "  Unable to retrieve database stats"
else
    echo "⚠️  Database '$DB_NAME' does not exist"
fi

# Test Elixir database configuration
echo ""
echo "🧪 Testing Elixir database configuration..."
if [ -f "config/test.exs" ]; then
    echo "✅ Found test configuration"

    # Check if DATABASE_HOST is set properly
    if [ -n "$DATABASE_HOST" ]; then
        echo "✅ DATABASE_HOST is set to: $DATABASE_HOST"
    else
        echo "⚠️  DATABASE_HOST not set, will use localhost"
    fi
else
    echo "⚠️  No test configuration found"
fi

echo ""
echo "🎉 Database health check completed!"
echo "================================"

# Summary
echo ""
echo "📋 Summary:"
echo "  ✅ PostgreSQL service is running"
echo "  ✅ Database connection is working"
if psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d postgres -t -c "SELECT 1 FROM pg_database WHERE datname='$DB_NAME';" | grep -q 1; then
    echo "  ✅ Target database exists"
else
    echo "  ⚠️  Target database needs to be created"
fi

echo ""
echo "🚀 Ready for Elixir application!"
