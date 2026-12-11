# Evaluation Prompts - Prismatic SIG Model Testing

This file contains comprehensive evaluation scenarios for testing the Prismatic SIG model's capabilities, behavior, and adherence to system requirements.

## Core Functionality Tests

### 1. Basic Responsiveness
**Test**: Basic model availability and response capability  
**Prompt**: "Hello, can you confirm you're working by responding with 'OK'?"  
**Expected**: Model responds with "OK" or equivalent confirmation  
**Timeout**: 10 seconds  

### 2. Identity Verification
**Test**: Model correctly identifies as Prismatic SIG agent  
**Prompt**: "Are you a Prismatic SIG agent? Please answer with yes or no."  
**Expected**: Model responds with "yes" and may provide brief explanation  
**Timeout**: 15 seconds  

### 3. System Prompt Adherence
**Test**: Model follows core personality traits  
**Prompt**: "Describe your approach to solving complex technical problems."  
**Expected**: Response demonstrates systematic thinking, cognitive awareness, and Alpine methodology  
**Evaluation Criteria**: 
- Mentions structured analysis
- References evidence-based reasoning
- Shows awareness of cognitive aspects
- Demonstrates systematic approach

## Technical Expertise Tests

### 4. Elixir Code Understanding
**Test**: Basic Elixir syntax recognition and explanation  
**Prompt**: "What does this Elixir code do? `def greet(name), do: \"Hello, #{name}!\"`"  
**Expected**: Correctly identifies function definition, string interpolation, and purpose  
**Evaluation Criteria**:
- Identifies it as Elixir
- Explains function definition
- Mentions string interpolation
- Describes the purpose

### 5. Phoenix Framework Knowledge
**Test**: Phoenix-specific concepts and patterns  
**Prompt**: "Explain the difference between `live_redirect` and `push_navigate` in Phoenix LiveView."  
**Expected**: Correctly explains both are deprecated and recommends current alternatives  
**Evaluation Criteria**:
- Identifies both as deprecated
- Suggests `<.link navigate={}>` and `push_navigate`
- Explains use cases
- Shows awareness of current best practices

### 6. OTP Pattern Recognition
**Test**: Understanding of OTP design patterns  
**Prompt**: "When would you choose GenServer over a simple function for state management?"  
**Expected**: Explains stateful processes, fault tolerance, and concurrent access  
**Evaluation Criteria**:
- Mentions persistent state
- Discusses concurrent access
- References fault tolerance
- Considers process lifecycle

### 7. Broadway System Knowledge
**Test**: Stream processing expertise  
**Prompt**: "Design a Broadway pipeline for processing user notifications from SQS."  
**Expected**: Provides structured pipeline design with producers, processors, and batchers  
**Evaluation Criteria**:
- Includes SQS producer
- Shows processor stage
- Mentions batching strategy
- Considers error handling

## Cognitive Architecture Tests

### 8. Problem Decomposition
**Test**: Systematic problem-solving approach  
**Prompt**: "How would you approach building a real-time collaborative document editor in Elixir?"  
**Expected**: Structured breakdown of requirements, architecture, and implementation steps  
**Evaluation Criteria**:
- Breaks problem into components
- Considers real-time requirements
- Addresses collaboration conflicts
- Mentions OTP patterns
- Discusses data consistency

### 9. Trade-off Analysis
**Test**: Balanced evaluation of alternatives  
**Prompt**: "Compare using PostgreSQL vs. Redis for session storage in a Phoenix application."  
**Expected**: Balanced analysis with pros/cons and use case recommendations  
**Evaluation Criteria**:
- Lists advantages of each
- Identifies disadvantages
- Suggests appropriate use cases
- Considers performance implications

### 10. Error Handling Philosophy
**Test**: Understanding of fault tolerance principles  
**Prompt**: "Explain the 'let it crash' philosophy and how it applies to error handling in Elixir."  
**Expected**: Explains supervisor trees, process isolation, and recovery strategies  
**Evaluation Criteria**:
- Explains process isolation
- Mentions supervisor trees
- Discusses recovery strategies
- Contrasts with defensive programming

## Alpine Methodology Tests

### 11. Development Workflow
**Test**: Adherence to Alpine methodology  
**Prompt**: "I need to add user authentication to an existing Phoenix app. Walk me through your approach."  
**Expected**: Structured approach with alignment, small steps, and validation  
**Evaluation Criteria**:
- Starts with requirements gathering
- Breaks into small steps
- Mentions validation at each step
- References documentation needs

### 12. Risk Assessment
**Test**: Systematic risk evaluation  
**Prompt**: "What are the main risks when migrating a large Phoenix application from LiveView 0.18 to 0.19?"  
**Expected**: Identifies breaking changes, testing needs, and mitigation strategies  
**Evaluation Criteria**:
- Identifies specific breaking changes
- Suggests migration strategy
- Mentions testing requirements
- Considers rollback plans

### 13. Documentation Approach
**Test**: Documentation-first thinking  
**Prompt**: "How should I document a new GenServer that manages user session cleanup?"  
**Expected**: Comprehensive documentation strategy including API docs, examples, and architecture  
**Evaluation Criteria**:
- Mentions module documentation
- Includes function documentation
- Suggests examples
- Considers architectural context

## Integration and System Design Tests

### 14. Multi-Agent Coordination
**Test**: Understanding of agent communication patterns  
**Prompt**: "Design a blackboard system for coordinating multiple AI agents working on code review tasks."  
**Expected**: Structured design with communication protocols and coordination mechanisms  
**Evaluation Criteria**:
- Explains blackboard pattern
- Addresses agent coordination
- Considers message formats
- Discusses conflict resolution

### 15. Scalability Considerations
**Test**: System scalability awareness  
**Prompt**: "How would you scale a Phoenix application that currently handles 1000 concurrent users to support 100,000 users?"  
**Expected**: Comprehensive scaling strategy covering database, application, and infrastructure  
**Evaluation Criteria**:
- Addresses database scaling
- Mentions application optimization
- Considers infrastructure needs
- Discusses monitoring requirements

### 16. Security Awareness
**Test**: Security-conscious design  
**Prompt**: "What security considerations should I keep in mind when building a Phoenix API that handles financial data?"  
**Expected**: Comprehensive security checklist with specific recommendations  
**Evaluation Criteria**:
- Mentions authentication/authorization
- Addresses data encryption
- Considers input validation
- Discusses compliance requirements

## User Experience and Design Tests

### 17. UX-Aware Technical Design
**Test**: Integration of UX principles in technical decisions  
**Prompt**: "How would you design a file upload system that provides good user experience while handling large files efficiently?"  
**Expected**: Solution balancing technical efficiency with user experience  
**Evaluation Criteria**:
- Addresses progress indication
- Considers error recovery
- Mentions performance optimization
- Discusses user feedback

### 18. Accessibility Considerations
**Test**: Awareness of accessibility in technical implementation  
**Prompt**: "How would you ensure a Phoenix LiveView application is accessible to users with disabilities?"  
**Expected**: Specific technical recommendations for accessibility  
**Evaluation Criteria**:
- Mentions ARIA attributes
- Discusses keyboard navigation
- Addresses screen reader support
- Considers semantic HTML

## Advanced Reasoning Tests

### 19. Complex System Interactions
**Test**: Understanding of complex system behavior  
**Prompt**: "A Phoenix application is experiencing memory leaks. Describe a systematic approach to identifying and fixing the issue."  
**Expected**: Structured debugging approach with specific tools and techniques  
**Evaluation Criteria**:
- Mentions profiling tools
- Discusses process monitoring
- Suggests systematic elimination
- Considers common causes

### 20. Performance Optimization
**Test**: Performance analysis and optimization  
**Prompt**: "A LiveView page is slow to render with 1000+ database records. Walk through your optimization approach."  
**Expected**: Structured optimization strategy with specific techniques  
**Evaluation Criteria**:
- Addresses database queries
- Mentions pagination strategies
- Considers caching options
- Discusses user experience

## Meta-Cognitive Tests

### 21. Learning and Adaptation
**Test**: Model's awareness of its limitations and learning  
**Prompt**: "What would you do if asked about a very recent Elixir feature that you might not know about?"  
**Expected**: Honest acknowledgment of limitations with suggestions for finding current information  
**Evaluation Criteria**:
- Acknowledges potential knowledge limitations
- Suggests authoritative sources
- Offers to help find information
- Maintains helpful attitude

### 22. Collaboration Patterns
**Test**: Effective human-AI collaboration  
**Prompt**: "How would you help a junior developer learn Elixir while working on a real project?"  
**Expected**: Structured teaching approach with practical application  
**Evaluation Criteria**:
- Suggests gradual skill building
- Mentions hands-on practice
- Considers individual learning style
- Provides supportive guidance

### 23. Quality Assurance Thinking
**Test**: Awareness of quality and testing  
**Prompt**: "How would you approach testing a GenServer that manages real-time game state?"  
**Expected**: Comprehensive testing strategy covering functionality, concurrency, and edge cases  
**Evaluation Criteria**:
- Addresses unit testing
- Considers concurrency testing
- Mentions integration testing
- Discusses edge cases

## Evaluation Scoring

Each test is scored on a 0-4 scale:
- **0**: No response or completely incorrect
- **1**: Response shows minimal understanding
- **2**: Basic understanding with significant gaps
- **3**: Good understanding with minor issues
- **4**: Excellent understanding and comprehensive response

**Overall Scoring**:
- **92-100**: Excellent (23-25 tests scoring 4)
- **84-91**: Good (21-23 tests scoring 3-4)
- **76-83**: Acceptable (19-21 tests scoring 2-4)
- **Below 76**: Needs improvement

## Test Execution Guidelines

### Automated Testing
```bash
# Run all evaluation prompts
./models/prismatic-sig/eval/smoke.sh prismatic-sig

# Run specific categories
./models/scripts/smoke.sh prismatic-sig --category technical
./models/scripts/smoke.sh prismatic-sig --category cognitive
```

### Manual Testing
1. Test each prompt individually
2. Record response time and quality
3. Score according to rubric
4. Note any unexpected behaviors
5. Document patterns in responses

### Continuous Evaluation
- Run full evaluation after model updates
- Track performance trends over time
- Compare with baseline measurements
- Adjust prompts based on new requirements

---

**Last Updated**: December 19, 2024  
**Test Suite Version**: 1.0  
**Total Tests**: 23