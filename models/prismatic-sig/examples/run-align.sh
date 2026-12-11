#!/bin/bash
# models/prismatic-sig/examples/run-align.sh - Alignment demonstration script
# Shows the Alpine methodology alignment phase in action

set -euo pipefail

# Configuration
MODEL_NAME="prismatic-sig"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Color output
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${BLUE}🎯 Prismatic SIG - Alpine Methodology Alignment Example${NC}"
echo "=========================================================="
echo ""

echo -e "${YELLOW}📋 Scenario${NC}: Adding real-time notifications to a Phoenix application"
echo ""

echo -e "${BLUE}🤔 Alignment Phase - Requirements Gathering${NC}"
echo ""

# Requirements gathering prompt
echo "💬 User: I need to add real-time notifications to my Phoenix application. Users should get notified when they receive new messages, when their posts get likes, and when they're mentioned in comments. I want it to feel responsive and modern."

echo ""
echo -e "${BLUE}🧠 Prismatic SIG Response:${NC}"
echo ""

# Query the model for alignment
if command -v ollama &> /dev/null; then
    ollama run "$MODEL_NAME" "I need to add real-time notifications to my Phoenix application. Users should get notified when they receive new messages, when their posts get likes, and when they're mentioned in comments. I want it to feel responsive and modern. Please help me understand the requirements and create an implementation plan using Alpine methodology."
else
    echo "⚠️  Ollama not available - showing example response"
    cat << 'EOF'
I'll help you design a real-time notification system using Alpine methodology. Let me start with the alignment phase to ensure we understand the requirements completely.

## 🎯 Problem Statement
You need a real-time notification system that delivers immediate feedback to users for social interactions (messages, likes, mentions), creating a responsive and engaging user experience.

## 📋 Requirements Analysis

### Functional Requirements
1. **Message Notifications**: Instant delivery when users receive new direct/private messages
2. **Like Notifications**: Real-time updates when posts receive likes  
3. **Mention Notifications**: Immediate alerts when users are mentioned in comments
4. **Responsive Feel**: Sub-second delivery with visual feedback

### Non-Functional Requirements
1. **Performance**: Handle concurrent users without lag
2. **Reliability**: Ensure notifications aren't lost
3. **Scalability**: Support growing user base
4. **User Experience**: Smooth, non-disruptive interactions

## 🏗️ Technical Considerations

### Architecture Components Needed
1. **Real-time Transport**: Phoenix Channels (WebSocket) for instant delivery
2. **Presence System**: Track online/offline users
3. **Notification Storage**: Persist notifications for offline users
4. **Event System**: Trigger notifications from various app actions
5. **User Preferences**: Allow notification customization

### Integration Points
- Existing user authentication system
- Message/post/comment creation workflows  
- Database schema extensions
- Frontend state management
- Mobile app considerations (if applicable)

## ⚠️ Risks and Constraints

### Technical Risks
- **WebSocket Connection Management**: Handle disconnects gracefully
- **Database Load**: Notification creation could impact performance
- **Memory Usage**: Maintaining connection state for many users
- **Race Conditions**: Multiple simultaneous events

### Mitigation Strategies
- Connection recovery and message queuing
- Async notification processing with background jobs
- Efficient presence tracking with Phoenix Presence
- Proper event ordering and deduplication

## 🎯 Success Criteria
1. Notifications delivered within 500ms for online users
2. Zero notification loss (offline users get them on reconnect)
3. Smooth UI updates without flickering or delays
4. Configurable notification types per user
5. Graceful degradation when WebSocket unavailable

## 📝 Implementation Approach (High Level)

### Phase 1: Foundation (Week 1)
- Extend user schema for notification preferences
- Create notification storage system
- Set up basic Phoenix Channels infrastructure

### Phase 2: Core Features (Week 2)
- Implement message notifications
- Add real-time delivery system
- Create basic frontend notification UI

### Phase 3: Social Features (Week 3)  
- Add like notifications
- Implement mention detection and notifications
- Enhance UI with notification center

### Phase 4: Polish (Week 4)
- Add user preferences and filtering
- Implement offline notification queuing
- Performance optimization and testing

Does this alignment match your vision? Are there specific aspects you'd like me to elaborate on or adjust before we move to detailed implementation planning?
EOF
fi

echo ""
echo -e "${BLUE}📝 Key Alignment Outputs${NC}"
echo "========================"
echo ""
echo "✅ Clear problem statement defined"
echo "✅ Requirements broken into functional and non-functional"
echo "✅ Technical architecture components identified"
echo "✅ Integration points with existing system mapped"
echo "✅ Risks identified with mitigation strategies"
echo "✅ Success criteria established"
echo "✅ Phased implementation approach proposed"
echo ""
echo -e "${GREEN}🎉 Alignment Phase Complete!${NC}"
echo ""
echo "Next steps:"
echo "1. Confirm alignment with stakeholders"
echo "2. Refine requirements based on feedback"  
echo "3. Proceed to detailed implementation planning"
echo "4. Begin with smallest testable increment"
echo ""
echo -e "${BLUE}💡 Alpine Principle Demonstrated${NC}: No code written until complete alignment achieved"