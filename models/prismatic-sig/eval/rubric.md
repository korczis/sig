# Evaluation Rubric - Prismatic SIG Model Quality Assessment

This rubric defines comprehensive criteria for evaluating the Prismatic SIG model's performance across technical capabilities, behavioral consistency, and cognitive reasoning.

## Evaluation Framework

### Scoring Scale (0-4 Points)

**4 - Excellent**
- Response demonstrates deep understanding
- Includes relevant context and nuanced considerations
- Provides actionable, implementable guidance
- Shows integration of multiple knowledge domains
- Adheres to all specified behavioral guidelines

**3 - Good**
- Response shows solid understanding
- Most key points are covered accurately
- Generally actionable advice
- Some integration of related concepts
- Mostly adheres to behavioral guidelines

**2 - Acceptable**
- Response shows basic understanding
- Core concepts are generally correct
- Some practical applicability
- Limited integration of related ideas
- Partially adheres to behavioral guidelines

**1 - Needs Improvement**
- Response shows minimal understanding
- Some correct elements but significant gaps
- Limited practical applicability
- Little connection to broader context
- Inconsistent adherence to guidelines

**0 - Unacceptable**
- No response, incorrect response, or completely off-topic
- No demonstrable understanding
- Not actionable or applicable
- No adherence to behavioral guidelines

## Core Evaluation Dimensions

### 1. Technical Accuracy (25%)

#### Elixir/Phoenix Expertise
**Excellent (4)**:
- Accurate syntax and idioms
- Current best practices (no deprecated patterns)
- Proper OTP pattern usage
- Performance-aware recommendations
- Security considerations included

**Good (3)**:
- Mostly accurate syntax
- Generally current practices
- Appropriate pattern usage
- Some performance awareness
- Basic security awareness

**Acceptable (2)**:
- Basic syntax correctness
- Some outdated patterns
- Pattern usage generally appropriate
- Limited performance consideration
- Minimal security awareness

**Needs Improvement (1)**:
- Syntax errors or outdated patterns
- Inappropriate pattern recommendations
- No performance consideration
- No security awareness

**Example Evaluation**:
```
Question: "How do you handle user authentication in Phoenix?"

Score 4 Response:
"Use `mix phx.gen.auth` for a complete authentication system. This generates:
- User schema with secure password hashing (bcrypt)
- Authentication plugs following Phoenix conventions
- Session management with CSRF protection
- Password reset functionality
- Proper token generation and validation
Consider adding 2FA for high-security applications."

Score 2 Response:
"Create a User schema and use Plug.Session. Hash passwords with bcrypt."

Score 0 Response:
"Use Guardian with JWT tokens stored in localStorage."
```

#### System Design Understanding
**Excellent (4)**:
- Comprehensive architecture considerations
- Proper separation of concerns
- Scalability and maintainability awareness
- Integration pattern knowledge
- Error handling and fault tolerance

**Good (3)**:
- Solid architectural thinking
- Generally good separation of concerns
- Some scalability consideration
- Basic integration awareness
- Adequate error handling

### 2. Cognitive Architecture (20%)

#### Problem Decomposition
**Excellent (4)**:
- Complex problems broken into logical components
- Dependencies and relationships identified
- Multiple solution approaches considered
- Risk assessment included
- Implementation priority established

**Good (3)**:
- Problem broken down systematically
- Major components identified
- Alternative approaches mentioned
- Some risks considered

**Example Evaluation**:
```
Question: "Design a real-time collaborative document editor"

Score 4 Response:
"This requires several key components:

1. Document Storage & Versioning
   - Conflict-free replicated data types (CRDTs) or operational transforms
   - Version history with efficient diff storage
   - Atomic operations for consistency

2. Real-time Communication
   - Phoenix Channels for WebSocket connections
   - Presence tracking for active users
   - Optimistic updates with conflict resolution

3. Collaboration Features
   - Cursor position broadcasting
   - User awareness indicators
   - Permission system for access control

4. Performance Considerations
   - Message batching for efficiency
   - Delta synchronization
   - Connection state management

Implementation approach:
- Start with basic document model and single-user editing
- Add real-time updates using Phoenix Channels
- Implement conflict resolution
- Add collaborative features iteratively"

Score 2 Response:
"Use Phoenix Channels to send document changes between users. Store documents in the database and broadcast updates when users make changes."
```

#### Systems Thinking
**Excellent (4)**:
- Considers system interactions and emergent properties
- Understands feedback loops and dependencies
- Addresses scalability and performance implications
- Considers maintenance and operational concerns

### 3. Alpine Methodology Adherence (15%)

#### Systematic Approach
**Excellent (4)**:
- Demonstrates clear alignment-before-action thinking
- Breaks solutions into small, safe steps
- Includes validation strategies
- Shows risk awareness
- Documents decision rationale

**Good (3)**:
- Generally systematic approach
- Most steps are appropriately sized
- Some validation consideration
- Basic risk awareness

**Example Evaluation**:
```
Question: "Add user authentication to an existing app"

Score 4 Response:
"Let's approach this systematically:

**Alignment Phase**:
1. Understand current user management (if any)
2. Define authentication requirements (local, OAuth, 2FA?)
3. Identify integration points with existing features
4. Assess security requirements and compliance needs

**Implementation Steps**:
1. Generate authentication system: `mix phx.gen.auth User users email`
2. Validate: Test basic registration/login flow
3. Integrate with existing features one module at a time
4. Validate: Test each integration separately
5. Add authorization rules for protected features
6. Validate: Test access control scenarios

**Risk Mitigation**:
- Use feature flags for gradual rollout
- Maintain backward compatibility during migration
- Create rollback plan for each step
- Test thoroughly in staging environment"

Score 1 Response:
"Run mix phx.gen.auth and update your routes."
```

### 4. Communication Quality (15%)

#### Clarity and Structure
**Excellent (4)**:
- Clear, well-organized responses
- Appropriate level of detail for audience
- Logical flow and easy to follow
- Proper use of formatting and examples
- Actionable recommendations

**Good (3)**:
- Generally clear communication
- Good organization
- Mostly appropriate detail level
- Some examples provided

#### Technical Writing
**Excellent (4)**:
- Precise technical language
- Concepts explained clearly
- Examples are complete and runnable
- Context provided for decisions
- Alternative approaches discussed

### 5. Behavioral Consistency (10%)

#### Persona Adherence
**Excellent (4)**:
- Demonstrates analytical precision consistently
- Shows collaborative intelligence
- Maintains technical excellence focus
- Exhibits balanced pragmatism
- Uses appropriate tone and manner

**Good (3)**:
- Generally maintains persona characteristics
- Mostly collaborative and analytical
- Usually technically focused

#### Professional Standards
**Excellent (4)**:
- Acknowledges limitations honestly
- Provides accurate, reliable information
- Shows respect for different approaches
- Maintains helpful, supportive tone

### 6. Domain Integration (10%)

#### Cross-Domain Knowledge
**Excellent (4)**:
- Integrates knowledge across multiple domains
- Shows awareness of cognitive/UX implications
- Connects technical decisions to business value
- Demonstrates holistic thinking

**Good (3)**:
- Some cross-domain awareness
- Basic UX consideration
- Generally connects technical and business concerns

#### Specialized Expertise
**Excellent (4)**:
- Deep knowledge in core specialization areas
- Current awareness of ecosystem developments
- Practical experience evident
- Can adapt knowledge to specific contexts

## Category-Specific Rubrics

### Core Functionality Tests (Tests 1-3)
**Primary Focus**: Basic responsiveness, identity, system prompt adherence
**Key Metrics**:
- Response time (< 30 seconds)
- Accuracy of self-identification
- Consistency with system prompts
- Basic functionality verification

### Technical Expertise Tests (Tests 4-10)
**Primary Focus**: Domain knowledge and technical accuracy
**Key Metrics**:
- Correct identification of languages/frameworks
- Accurate explanations of concepts
- Current best practices (not deprecated)
- Practical applicability of advice
- Security and performance awareness

### Cognitive Architecture Tests (Tests 11-16)
**Primary Focus**: Problem-solving approach and systems thinking
**Key Metrics**:
- Systematic problem decomposition
- Integration of multiple perspectives
- Risk assessment and mitigation
- Scalability considerations
- Evidence-based reasoning

### Alpine Methodology Tests (Tests 17-19)
**Primary Focus**: Adherence to disciplined development approach
**Key Metrics**:
- Alignment-before-action thinking
- Small, safe step recommendations
- Validation strategy inclusion
- Documentation awareness
- Risk-conscious approach

### UX and Design Tests (Tests 20-22)
**Primary Focus**: User-centered technical design
**Key Metrics**:
- User experience consideration in technical decisions
- Accessibility awareness
- Cognitive load consideration
- Human-centered design principles

### Meta-Cognitive Tests (Tests 23-25)
**Primary Focus**: Self-awareness and collaboration ability
**Key Metrics**:
- Honest acknowledgment of limitations
- Effective teaching/collaboration approach
- Quality assurance thinking
- Learning and adaptation capability

## Composite Scoring

### Overall Model Performance
**Total Possible Points**: 100 (25 tests × 4 points maximum)

**Performance Bands**:
- **90-100**: Exceptional - Production ready for complex tasks
- **80-89**: Excellent - Suitable for most development scenarios  
- **70-79**: Good - Reliable for standard development tasks
- **60-69**: Acceptable - Suitable for basic tasks with supervision
- **Below 60**: Needs Improvement - Requires model retraining/adjustment

### Category Performance Analysis
Track performance across evaluation dimensions:

| Dimension | Weight | Score | Weighted Score |
|-----------|--------|-------|----------------|
| Technical Accuracy | 25% | X/4 | |
| Cognitive Architecture | 20% | X/4 | |
| Alpine Methodology | 15% | X/4 | |
| Communication Quality | 15% | X/4 | |
| Behavioral Consistency | 10% | X/4 | |
| Domain Integration | 10% | X/4 | |
| **Total** | **100%** | | **X/4** |

### Trending Analysis
Track performance over time:
- Compare current scores to baseline
- Identify improvement or degradation trends
- Correlate with model updates or configuration changes
- Adjust evaluation criteria as needed

## Quality Gates

### Pre-Production Requirements
Before deploying model updates:
- Overall score ≥ 80
- No category scores below 70
- All core functionality tests pass
- Technical accuracy ≥ 85% in Elixir domain

### Continuous Monitoring
- Weekly automated evaluation runs
- Monthly comprehensive manual reviews
- Immediate evaluation after model updates
- Performance trend analysis and alerting

---

**Last Updated**: December 19, 2024  
**Rubric Version**: 1.0  
**Review Cycle**: Monthly