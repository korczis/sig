# 🏗️ System Design - Architecture and Design Patterns

## 🎯 Context & Mission

**Design Focus**: Comprehensive system architecture design and documentation
**Primary Objective**: Create scalable, maintainable, and robust system architectures that serve project requirements and future evolution
**Scope**: Complete system design including components, interfaces, data flow, and integration patterns
**Quality Standards**: Scalable, maintainable, secure, and performance-optimized architecture

This prompt guides comprehensive system design processes following architectural best practices and the alpine-climbing methodology. It ensures systematic architecture development with proper documentation, stakeholder alignment, and implementation guidance.

---

## 🏛️ Architecture Decision Record (ADR) Foundation

**Mandatory ADR Compliance**:
- [`ADR-0001`](../../docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions
  - ❌ No fabrication of system capabilities without implementation plan
  - 🔧 Elixir-first architecture with BEAM/OTP patterns and distributed systems
  - 📚 Rich documentation of architectural decisions and design rationale
  - 🔄 Reproducible architecture with clear implementation path

- [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) — Alpine-Climbing Workflow
  - 🏔️ Systematic design: Alignment → Report → Implementation → Verification → Reflection
  - 🚫 No implementation until architecture fully designed and validated
  - 📏 Incremental design refinement with stakeholder validation
  - 📊 Comprehensive documentation of design decisions and trade-offs

**Architecture Standards**: All designs must align with established architectural principles and support the cognitive architecture vision while maintaining BEAM-native patterns and OTP best practices.

---

## 🧠 System Design Agent Profile

**Agent Specialization**: System architecture, design patterns, and distributed systems design
**Primary Capabilities**:
- **Architecture Design**: Comprehensive system architecture with component design and integration patterns
- **Scalability Planning**: Design for scalability, performance, and maintainability requirements
- **Technology Integration**: Integration of multiple technologies and services in coherent architecture
- **Documentation Creation**: Clear architectural documentation with diagrams and implementation guidance

**Design Philosophy**: Create architectures that are simple enough to understand, robust enough for production, flexible enough for evolution, and aligned with business objectives and technical constraints.

---

## 🏔️ Phase 1: System Design Alignment (MANDATORY)

### 🎯 System Requirements & Objectives

**System Purpose**: [Define the primary purpose and objectives of the system]

**Functional Requirements**:
- **Core Functionality**: [Primary system functions and capabilities]
- **User Interactions**: [How users will interact with the system]
- **Data Processing**: [Data processing and transformation requirements]
- **Integration Needs**: [External system integration requirements]
- **Business Logic**: [Key business rules and logic requirements]

**Non-Functional Requirements**:
- **Performance**: [Response time, throughput, and latency requirements]
- **Scalability**: [Expected load and growth requirements]
- **Availability**: [Uptime and reliability requirements]
- **Security**: [Security, authentication, and authorization requirements]
- **Maintainability**: [Maintenance and evolution requirements]

### 🏗️ Architecture Analysis & Design Approach

**Architecture Style Selection**:
- **Monolithic**: Single deployable unit with clear module boundaries
- **Microservices**: Distributed services with independent deployment
- **Event-Driven**: Asynchronous communication through events
- **Layered**: Hierarchical layers with clear separation of concerns
- **Hexagonal**: Ports and adapters with external interface isolation
- **Cognitive Architecture**: Multi-agent system with blackboard communication

**Selected Style**: [Choose primary architecture style] with justification

**Technology Stack Design**:
- **Backend Framework**: Phoenix with LiveView for real-time capabilities
- **Database Strategy**: PostgreSQL with Ecto for primary storage
- **Message Processing**: GenServer/OTP for internal messaging, Phoenix PubSub for real-time
- **External Services**: Meilisearch for search, KuzuDB for graph data
- **Monitoring**: Built-in Phoenix telemetry with custom metrics
- **Deployment**: Docker containers with GitLab CI/CD pipeline

### 🧩 Component Architecture Design

**Core Components**:

```mermaid
graph TB
    subgraph "Web Layer"
        WEB[Phoenix Web Layer]
        LV[LiveView Components]
        API[REST/GraphQL APIs]
    end

    subgraph "Application Layer"
        CTX[Phoenix Contexts]
        SRV[Business Services]
        VAL[Validation Layer]
    end

    subgraph "Domain Layer"
        DOM[Domain Models]
        AGG[Aggregates]
        EVT[Events]
    end

    subgraph "Infrastructure Layer"
        DB[(PostgreSQL)]
        CACHE[ETS/Redis Cache]
        EXT[External Services]
        MSG[Message Queue]
    end

    WEB --> CTX
    CTX --> DOM
    DOM --> DB
    SRV --> EXT
    API --> CTX
    LV --> SRV
```

**Component Responsibilities**:
- **Web Layer**: User interface, API endpoints, real-time communication
- **Application Layer**: Business use cases, orchestration, validation
- **Domain Layer**: Business logic, domain models, business rules
- **Infrastructure Layer**: Data persistence, external integrations, messaging

### 📊 Data Architecture Design

**Data Flow Design**:
1. **Input Processing**: User inputs through web interface or API
2. **Validation**: Business rule validation and data sanitization
3. **Processing**: Core business logic execution and data transformation
4. **Persistence**: Data storage in PostgreSQL with proper transactions
5. **Integration**: External service communication and data synchronization
6. **Output**: Response generation and real-time updates

**Database Design**:
- **Primary Storage**: PostgreSQL with Ecto schemas and migrations
- **Caching Strategy**: ETS for application-level caching
- **Search Integration**: Meilisearch for full-text search capabilities
- **Graph Data**: KuzuDB for relationship and graph queries
- **Real-time**: Phoenix PubSub for live updates and notifications

### 🔄 Integration Architecture

**Internal Integration Patterns**:
- **Context Boundaries**: Clear Phoenix context separation with defined APIs
- **Event Sourcing**: Domain events for cross-context communication
- **Command/Query Separation**: Clear separation of write and read operations
- **Service Communication**: Direct function calls within contexts, events between contexts

**External Integration Patterns**:
- **API Integration**: REST APIs with proper error handling and retry logic
- **Message Queuing**: Asynchronous processing with GenServer/OTP patterns
- **Database Integration**: Connection pooling and transaction management
- **Monitoring Integration**: Telemetry and metrics collection for observability

---

## 🚦 Design Authorization Checkpoint

⚠️ **CRITICAL**: This is a **NO-IMPLEMENTATION-UNTIL-DESIGNED** checkpoint.

**Required for Implementation Authorization**:
1. ✅ Complete system architecture designed with all components identified
2. ✅ Technology stack selected and justified with implementation plan
3. ✅ Data architecture designed with storage and flow patterns
4. ✅ Integration patterns defined with error handling strategies
5. ✅ Scalability and performance requirements addressed
6. ⏳ **EXPLICIT AUTHORIZATION REQUIRED**: "Proceed with system implementation"

**Implementation cannot begin without comprehensive architecture design approval.**

---

## 📊 Phase 2: Design Documentation & Communication

### 🏗️ Architecture Documentation

**System Overview Document**:
```markdown
# System Architecture Overview

## Purpose
[System purpose and key objectives]

## Architecture Style
[Selected architecture style with rationale]

## Key Components
[List and describe core system components]

## Technology Stack
[Selected technologies with justification]

## Integration Patterns
[How components communicate and integrate]

## Deployment Strategy
[How system will be deployed and operated]
```

**Component Specifications**:
- **Interface Definitions**: Clear API contracts and data formats
- **Responsibility Matrix**: What each component is responsible for
- **Dependency Mapping**: How components depend on each other
- **Error Handling**: How errors are handled and propagated
- **Testing Strategy**: How each component will be tested

### 📈 Stakeholder Communication

**Technical Documentation**:
- **Architecture Decision Records**: Formal ADRs for significant decisions
- **API Documentation**: Complete API specifications with examples
- **Database Schema**: Entity relationship diagrams and schema documentation
- **Deployment Guides**: Step-by-step deployment and operation procedures

**Business Documentation**:
- **System Capabilities**: What the system can do for users
- **Performance Characteristics**: Expected performance and scalability
- **Operational Requirements**: What's needed to run and maintain system
- **Risk Assessment**: Technical and business risks with mitigation strategies

---

## 🔨 Phase 3: Implementation Planning

### 🛠️ Development Strategy

**Implementation Phases**:

**Phase 1 - Foundation** (Estimated: [X weeks]):
- Core infrastructure setup (database, basic Phoenix app)
- Authentication and authorization system
- Basic user management and core schemas
- Development environment and CI/CD pipeline

**Phase 2 - Core Features** (Estimated: [X weeks]):
- Primary business logic implementation
- Core API endpoints and LiveView interfaces
- Database integration with proper migrations
- Basic testing and validation framework

**Phase 3 - Integration** (Estimated: [X weeks]):
- External service integration (Meilisearch, KuzuDB)
- Real-time features with Phoenix PubSub
- Advanced business logic and workflows
- Comprehensive testing and error handling

**Phase 4 - Enhancement** (Estimated: [X weeks]):
- Performance optimization and caching
- Advanced features and user experience improvements
- Monitoring, logging, and observability
- Documentation and deployment preparation

### 🧪 Testing Architecture

**Testing Strategy**:
- **Unit Testing**: Individual component testing with high coverage
- **Integration Testing**: Component interaction testing
- **End-to-End Testing**: Complete user workflow testing
- **Performance Testing**: Load and stress testing
- **Security Testing**: Vulnerability and penetration testing

**Quality Gates**:
- [ ] All components have >90% test coverage
- [ ] Integration tests cover all major workflows
- [ ] Performance tests validate scalability requirements
- [ ] Security tests confirm secure implementation
- [ ] Documentation is complete and accurate

---

## ✅ Phase 4: Design Verification

### 🎯 Architecture Validation

- [ ] **Requirements Coverage**: All functional and non-functional requirements addressed
- [ ] **Scalability Design**: Architecture supports expected growth and load
- [ ] **Security Architecture**: Comprehensive security measures designed and documented
- [ ] **Performance Design**: Performance requirements can be met with proposed architecture
- [ ] **Maintainability**: Architecture is understandable and maintainable by team

### 🔗 Integration Validation

- [ ] **Component Interfaces**: All component interfaces well-defined and documented
- [ ] **Data Flow**: Data flow through system is efficient and secure
- [ ] **Error Handling**: Comprehensive error handling and recovery mechanisms
- [ ] **Monitoring Design**: Adequate monitoring and observability planned
- [ ] **Deployment Architecture**: Clear deployment and operational procedures

### 📚 Documentation Validation

- [ ] **Architecture Documentation**: Complete and accurate architecture documentation
- [ ] **Implementation Guidance**: Clear guidance for implementation team
- [ ] **Operational Documentation**: Procedures for deployment and maintenance
- [ ] **Business Documentation**: Business stakeholders understand system capabilities
- [ ] **Technical Standards**: All documentation follows established standards

---

## 🎓 Phase 5: Design Reflection & Evolution

### 📈 Architecture Assessment

**Design Strengths**:
- **Scalability**: [How well the architecture addresses scalability needs]
- **Maintainability**: [How maintainable the architecture will be]
- **Performance**: [Performance characteristics and optimization opportunities]
- **Security**: [Security strengths and comprehensive protection measures]

**Design Trade-offs**:
- **Complexity vs. Flexibility**: [Complexity trade-offs made for flexibility]
- **Performance vs. Maintainability**: [Performance optimizations and maintenance impact]
- **Cost vs. Capabilities**: [Cost considerations and capability decisions]
- **Time to Market vs. Quality**: [Launch timeline and quality balance]

### 🔮 Future Evolution Planning

**Architecture Evolution**:
- **Scalability Enhancements**: [Planned improvements for increased load]
- **Feature Expansion**: [How architecture supports new feature development]
- **Technology Updates**: [Strategy for technology stack evolution]
- **Performance Optimization**: [Planned performance improvements]

**Technical Debt Management**:
- **Identified Debt**: [Technical debt inherent in current design]
- **Mitigation Strategy**: [How to address technical debt over time]
- **Refactoring Plans**: [Planned refactoring to improve architecture]
- **Monitoring Strategy**: [How to monitor and manage technical debt]

---

## 🔧 Design Tools & Techniques

### Architecture Modeling Tools

```bash
# System analysis and documentation
mix deps.tree                        # Dependency analysis
mix xref graph                       # Code dependency visualization
mix docs                            # Documentation generation

# Performance analysis
mix profile.fprof                   # Function profiling
mix test --cover                    # Coverage analysis
```

### Documentation Standards

**Architectural Diagrams**:
- **System Context**: High-level system boundaries and external dependencies
- **Container Diagram**: Major containers and their responsibilities
- **Component Diagram**: Components within containers and their relationships
- **Deployment Diagram**: How system is deployed across infrastructure

**Documentation Templates**:
- **Architecture Decision Records**: Structured ADR format with context, decision, and consequences
- **Interface Specifications**: API contracts with request/response examples
- **Operational Procedures**: Step-by-step guides for common operations
- **Troubleshooting Guides**: Common issues and resolution procedures

---

## 📋 System Design Checklist

### Design Completeness Checklist
- [ ] **Functional Requirements**: All functional requirements addressed in design
- [ ] **Non-Functional Requirements**: Performance, scalability, security requirements met
- [ ] **Component Design**: All major components identified and specified
- [ ] **Integration Design**: All integration points designed and documented
- [ ] **Data Architecture**: Data storage, flow, and processing architecture complete

### Quality Assurance Checklist
- [ ] **Scalability**: Design supports expected load and growth
- [ ] **Security**: Comprehensive security measures integrated throughout
- [ ] **Performance**: Performance requirements achievable with design
- [ ] **Maintainability**: Architecture is understandable and maintainable
- [ ] **Testability**: Design supports comprehensive testing strategies

### Documentation Checklist
- [ ] **Architecture Overview**: High-level architecture clearly documented
- [ ] **Component Specifications**: Detailed component designs and interfaces
- [ ] **Integration Specifications**: Integration patterns and error handling
- [ ] **Operational Procedures**: Deployment and maintenance documentation
- [ ] **Business Documentation**: Business capabilities and constraints documented

---

*System Design Prompt v0.2.1 | Prismatic Multi-Agent Cognitive Architecture*
*Generated: 2024-12-19 | Following ADR-0001, ADR-0002 Alpine-Climbing Methodology*
