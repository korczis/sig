# 📚 API Documentation - Comprehensive API Design and Documentation

## 🎯 Context & Mission

**Documentation Focus**: Comprehensive API documentation creation and maintenance
**Primary Objective**: Create clear, accurate, and comprehensive API documentation that enables developers to effectively use and integrate with system APIs
**Scope**: Complete API documentation including endpoints, schemas, examples, and integration guides
**Quality Standards**: Clear, accurate, complete, and maintainable API documentation with examples and best practices

This prompt guides comprehensive API documentation processes following documentation best practices and the alpine-climbing methodology. It ensures systematic documentation development with proper structure, examples, and maintenance procedures.

---

## 🏛️ Architecture Decision Record (ADR) Foundation

**Mandatory ADR Compliance**:
- [`ADR-0001`](../../docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions
  - ❌ No fabrication of API capabilities without actual implementation
  - 🔧 Elixir-first API patterns with Phoenix and Ecto integration
  - 📚 Rich documentation with comprehensive examples and usage patterns
  - 🔄 Reproducible API documentation with automated generation and validation

- [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) — Alpine-Climbing Workflow
  - 🏔️ Systematic documentation: Alignment → Report → Implementation → Verification → Reflection
  - 🚫 No API publication without complete and accurate documentation
  - 📏 Incremental documentation development with continuous validation
  - 📊 Comprehensive tracking of documentation completeness and accuracy

**Documentation Standards**: All API documentation must be accurate, complete, and maintainable with clear examples, error handling, and integration guidance.

---

## 🧠 API Documentation Agent Profile

**Agent Specialization**: API documentation, technical writing, and developer experience
**Primary Capabilities**:
- **API Analysis**: Deep understanding of API structure, endpoints, and data flows
- **Technical Writing**: Clear, concise technical writing optimized for developer audiences
- **Documentation Architecture**: Structured documentation organization with logical flow
- **Example Creation**: Comprehensive examples covering common use cases and edge cases

**Documentation Philosophy**: Create documentation that serves as the primary interface between the API and its users, making complex functionality accessible and easy to integrate while maintaining accuracy and completeness.

---

## 🏔️ Phase 1: API Documentation Alignment (MANDATORY)

### 🎯 Documentation Scope & Objectives

**API Documentation Purpose**: [Define the primary purpose and audience for API documentation]

**Documentation Scope**:
- **REST API Endpoints**: HTTP endpoints with methods, parameters, and responses
- **GraphQL API**: GraphQL schema, queries, mutations, and subscriptions (if applicable)
- **WebSocket APIs**: Real-time communication endpoints and message formats
- **Authentication**: Authentication and authorization mechanisms
- **Error Handling**: Error codes, messages, and recovery strategies
- **Rate Limiting**: Rate limiting policies and headers
- **Versioning**: API versioning strategy and compatibility information

**Target Audiences**:
- **Frontend Developers**: Building user interfaces that consume the API
- **Backend Developers**: Integrating with the API from other services
- **Mobile Developers**: Building mobile applications using the API
- **Third-Party Integrators**: External developers building integrations
- **Quality Assurance**: Testing teams validating API functionality

### 📊 API Analysis & Structure

**API Architecture Overview**:
- **Base URL**: [https://api.example.com/v1]
- **Authentication**: [Bearer token, API key, OAuth 2.0]
- **Content Types**: [application/json, multipart/form-data]
- **Response Formats**: [JSON, XML, CSV - specify supported formats]
- **Rate Limiting**: [Requests per minute/hour limits]

**Endpoint Categories**:
- **Authentication**: Login, logout, token refresh, user registration
- **User Management**: User CRUD operations, profile management
- **Core Resources**: Primary business entities and their operations
- **Search & Filtering**: Search endpoints with filtering and pagination
- **File Operations**: Upload, download, and file management
- **Real-time**: WebSocket connections and live data streams

### 🔍 API Endpoint Documentation Structure

**Standard Endpoint Documentation Template**:

```markdown
## GET /api/v1/users/{id}

### Description
Retrieves detailed information for a specific user by ID.

### Authentication
- **Required**: Yes
- **Type**: Bearer Token
- **Scopes**: `users:read`

### Parameters

#### Path Parameters
| Name | Type | Required | Description |
|------|------|----------|-------------|
| id | integer | Yes | Unique user identifier |

#### Query Parameters
| Name | Type | Required | Default | Description |
|------|------|----------|---------|-------------|
| include | string | No | "" | Comma-separated list of related resources to include |
| fields | string | No | "*" | Comma-separated list of fields to return |

### Request Example
```http
GET /api/v1/users/123?include=profile,preferences&fields=id,name,email
Authorization: Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...
Accept: application/json
```

### Response Examples

#### Success Response (200 OK)
```json
{
  "data": {
    "id": 123,
    "name": "John Doe",
    "email": "john.doe@example.com",
    "profile": {
      "bio": "Software developer",
      "location": "San Francisco, CA"
    },
    "preferences": {
      "theme": "dark",
      "notifications": true
    }
  },
  "meta": {
    "timestamp": "2024-12-19T10:30:00Z",
    "version": "1.0"
  }
}
```

#### Error Responses

**404 Not Found**
```json
{
  "error": {
    "code": "USER_NOT_FOUND",
    "message": "User with ID 123 not found",
    "details": {
      "resource": "user",
      "id": 123
    }
  }
}
```

**403 Forbidden**
```json
{
  "error": {
    "code": "INSUFFICIENT_PERMISSIONS",
    "message": "Insufficient permissions to access this user",
    "details": {
      "required_scope": "users:read",
      "current_scopes": ["profile:read"]
    }
  }
}
```

### Response Schema
```json
{
  "type": "object",
  "properties": {
    "data": {
      "type": "object",
      "properties": {
        "id": {"type": "integer"},
        "name": {"type": "string"},
        "email": {"type": "string", "format": "email"}
      }
    }
  }
}
```
```

### 🔒 Authentication Documentation

**Authentication Methods**:
- **Bearer Token**: JWT tokens for API authentication
- **API Keys**: Long-lived keys for service-to-service authentication
- **OAuth 2.0**: Third-party application authorization (if applicable)

**Authentication Flow Documentation**:
```markdown
### Authentication Flow

1. **Obtain Access Token**
   ```http
   POST /api/v1/auth/login
   Content-Type: application/json

   {
     "email": "user@example.com",
     "password": "secure_password"
   }
   ```

2. **Use Token in Requests**
   ```http
   GET /api/v1/protected-resource
   Authorization: Bearer <access_token>
   ```

3. **Handle Token Expiration**
   ```http
   POST /api/v1/auth/refresh
   Authorization: Bearer <refresh_token>
   ```
```

### 📝 Error Handling Documentation

**Error Response Format**:
```json
{
  "error": {
    "code": "ERROR_CODE",
    "message": "Human-readable error message",
    "details": {
      "field": "Additional error context"
    },
    "timestamp": "2024-12-19T10:30:00Z",
    "request_id": "req_123456"
  }
}
```

**Common Error Codes**:
- **400 Bad Request**: Invalid request format or parameters
- **401 Unauthorized**: Missing or invalid authentication
- **403 Forbidden**: Insufficient permissions
- **404 Not Found**: Resource not found
- **422 Unprocessable Entity**: Validation errors
- **429 Too Many Requests**: Rate limit exceeded
- **500 Internal Server Error**: Server error

---

## 🚦 Documentation Authorization Checkpoint

⚠️ **CRITICAL**: This is a **NO-PUBLICATION-UNTIL-DOCUMENTED** checkpoint.

**Required for Documentation Publication**:
1. ✅ Complete API analysis with all endpoints identified and documented
2. ✅ Authentication and authorization mechanisms clearly explained
3. ✅ Comprehensive examples for all major use cases
4. ✅ Error handling and troubleshooting guidance provided
5. ✅ Integration guides and best practices documented
6. ⏳ **EXPLICIT AUTHORIZATION REQUIRED**: "Proceed with API documentation publication"

**API documentation cannot be published without comprehensive content validation.**

---

## 📊 Phase 2: Documentation Development & Structure

### 🏗️ Documentation Organization

**Documentation Structure**:
```
API Documentation/
├── Overview
│   ├── Introduction
│   ├── Base URL and Versioning
│   ├── Authentication Overview
│   └── Rate Limiting
├── Authentication
│   ├── Authentication Methods
│   ├── Token Management
│   └── OAuth 2.0 Flow (if applicable)
├── Endpoints
│   ├── User Management
│   ├── Core Resources
│   ├── Search and Filtering
│   └── File Operations
├── Schemas
│   ├── Request Schemas
│   ├── Response Schemas
│   └── Error Schemas
├── Examples
│   ├── Quick Start Guide
│   ├── Common Use Cases
│   └── Integration Examples
├── SDKs and Libraries
│   ├── Official SDKs
│   ├── Community Libraries
│   └── Code Examples
└── Support
    ├── Troubleshooting
    ├── FAQ
    └── Contact Information
```

### 📚 Integration Guides

**Quick Start Guide**:
```markdown
# Quick Start Guide

## 1. Get API Credentials
Register for API access and obtain your authentication credentials.

## 2. Make Your First Request
```bash
curl -X GET "https://api.example.com/v1/users/me" \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "Accept: application/json"
```

## 3. Handle the Response
```json
{
  "data": {
    "id": 123,
    "name": "Your Name",
    "email": "your.email@example.com"
  }
}
```
```

**SDK Examples**:
```markdown
### JavaScript SDK Example
```javascript
import { ApiClient } from '@example/api-sdk';

const client = new ApiClient({
  baseUrl: 'https://api.example.com/v1',
  apiKey: 'your-api-key'
});

// Get user information
const user = await client.users.getById(123);
console.log(user.data);
```

### Elixir SDK Example
```elixir
# Using HTTPoison or Req
def get_user(client, user_id) do
  Req.get!("#{client.base_url}/users/#{user_id}",
    headers: [
      {"Authorization", "Bearer #{client.token}"},
      {"Accept", "application/json"}
    ]
  )
end
```
```

### 🔍 Testing Documentation

**API Testing Examples**:
```markdown
### Testing with curl
```bash
# Test authentication endpoint
curl -X POST "https://api.example.com/v1/auth/login" \
  -H "Content-Type: application/json" \
  -d '{"email":"test@example.com","password":"test123"}'

# Test protected endpoint
curl -X GET "https://api.example.com/v1/users/me" \
  -H "Authorization: Bearer $TOKEN"
```

### Testing with Postman
1. Import the Postman collection from `/postman/collection.json`
2. Set environment variables for `base_url` and `access_token`
3. Run the collection to test all endpoints
```

---

## ✅ Phase 3: Documentation Quality Assurance

### 🎯 Content Validation

- [ ] **Accuracy**: All documented endpoints match actual API implementation
- [ ] **Completeness**: All public endpoints are documented with full details
- [ ] **Examples**: Every endpoint has working request/response examples
- [ ] **Error Handling**: All error scenarios documented with proper codes
- [ ] **Authentication**: Authentication methods clearly explained with examples

### 📊 Documentation Testing

- [ ] **Example Verification**: All code examples tested and verified working
- [ ] **Link Validation**: All internal and external links work correctly
- [ ] **Schema Accuracy**: Response schemas match actual API responses
- [ ] **Integration Testing**: Integration guides tested with real implementations
- [ ] **SDK Compatibility**: SDK examples compatible with current SDK versions

### 🔒 Security Review

- [ ] **Sensitive Data**: No sensitive information exposed in examples
- [ ] **Authentication Security**: Security best practices clearly documented
- [ ] **Rate Limiting**: Rate limiting policies accurately documented
- [ ] **HTTPS Usage**: All examples use HTTPS endpoints
- [ ] **Token Security**: Token handling best practices included

---

## 🔨 Phase 4: Documentation Maintenance

### 🔄 Automated Documentation

**Documentation Generation**:
```elixir
# Phoenix API documentation with ExDoc and OpenAPI
defmodule MyAppWeb.ApiSpec do
  use OpenApiSpex

  @impl OpenApiSpex
  def spec do
    %OpenApi{
      servers: [%Server{url: "https://api.example.com/v1"}],
      info: %Info{
        title: "MyApp API",
        version: "1.0.0",
        description: "Comprehensive API for MyApp"
      },
      paths: paths()
    }
  end

  defp paths do
    # Generate paths from Phoenix routes and controller specs
  end
end
```

**Continuous Integration**:
```yaml
# GitLab CI job for documentation validation
validate_docs:
  stage: test
  script:
    - mix docs
    - mix openapi.spec.json --spec MyAppWeb.ApiSpec
    - npm run validate-openapi spec.json
    - curl -f https://api.example.com/v1/health
  artifacts:
    paths:
      - doc/
      - spec.json
```

### 📈 Documentation Metrics

**Quality Metrics**:
- **Coverage**: Percentage of endpoints documented
- **Accuracy**: Percentage of examples that work correctly
- **Completeness**: Percentage of documented features with full details
- **Freshness**: Age of documentation relative to API changes
- **Usage**: Documentation page views and user engagement

**Monitoring and Alerts**:
- API changes without documentation updates
- Broken examples or invalid response schemas
- High error rates on documented endpoints
- User feedback indicating documentation issues

---

## 🎓 Phase 5: Documentation Evolution & Improvement

### 📊 User Feedback Integration

**Feedback Collection**:
- Documentation rating and comment systems
- User surveys about documentation quality
- Support ticket analysis for common confusion points
- Developer community feedback and suggestions

**Improvement Implementation**:
- Regular documentation reviews based on feedback
- Proactive updates for frequently asked questions
- Enhanced examples for commonly misunderstood features
- Better organization based on user behavior patterns

### 🚀 Advanced Documentation Features

**Interactive Documentation**:
- API explorer with live request/response testing
- Interactive schema validation and examples
- Code snippet generation for multiple languages
- Real-time API status and health information

**Developer Experience Enhancements**:
- Searchable documentation with faceted search
- Progressive disclosure for complex topics
- Context-sensitive help and tooltips
- Integration with development tools and IDEs

---

## 🔧 Documentation Tools & Standards

### Documentation Generation Tools

```bash
# Phoenix/Elixir documentation tools
mix docs                           # Generate ExDoc documentation
mix openapi.spec.json             # Generate OpenAPI specification
mix test.integration              # Test API integration examples

# Documentation validation
npm run swagger-codegen validate  # Validate OpenAPI spec
htmlproofer _site                 # Validate HTML links
markdownlint docs/               # Validate Markdown format
```

### Documentation Standards

**Style Guide**:
- Use active voice and present tense
- Include practical examples for every concept
- Structure content with clear headings and navigation
- Use consistent terminology throughout documentation
- Provide troubleshooting information for common issues

**Technical Standards**:
- All examples must be working and tested
- Response schemas must match actual API responses
- Error codes must be accurate and complete
- Authentication examples must use secure practices
- Rate limiting information must be current and accurate

---

## 📋 API Documentation Checklist

### Content Completeness Checklist
- [ ] **API Overview**: Clear introduction and getting started guide
- [ ] **Authentication**: Complete authentication documentation with examples
- [ ] **All Endpoints**: Every public endpoint documented with full details
- [ ] **Schemas**: Request/response schemas for all endpoints
- [ ] **Error Handling**: Comprehensive error documentation with codes and examples
- [ ] **Rate Limiting**: Clear rate limiting policies and headers

### Quality Assurance Checklist
- [ ] **Working Examples**: All code examples tested and verified working
- [ ] **Accurate Information**: Documentation matches actual API implementation
- [ ] **Clear Writing**: Content is clear, concise, and well-organized
- [ ] **Comprehensive Coverage**: All features and edge cases documented
- [ ] **User-Friendly**: Documentation serves target developer audiences effectively

### Maintenance Checklist
- [ ] **Version Control**: Documentation versioned with API releases
- [ ] **Automated Updates**: Automated documentation generation where possible
- [ ] **Feedback Integration**: Process for collecting and acting on user feedback
- [ ] **Regular Reviews**: Schedule for regular documentation review and updates
- [ ] **Metrics Monitoring**: Tracking documentation usage and effectiveness

---

*API Documentation Prompt v0.2.1 | Prismatic Multi-Agent Cognitive Architecture*
*Generated: 2024-12-19 | Following ADR-0001, ADR-0002 Alpine-Climbing Methodology*
