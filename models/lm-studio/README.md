# LM Studio Integration

## Overview

This directory contains LM Studio configuration profiles for running Sig models through the LM Studio platform. LM Studio provides a user-friendly GUI alternative to Ollama with advanced model management features.

## What is LM Studio?

LM Studio is a desktop application that makes it easy to run large language models locally. It provides:

- **GUI Interface**: User-friendly model management and chat interface
- **Model Discovery**: Browse and download models from Hugging Face
- **Performance Monitoring**: Real-time resource usage and performance metrics
- **API Server**: Compatible REST API for integration with other tools
- **Advanced Settings**: Fine-grained control over model parameters

## Available Profiles

### Prismatic SIG Profile
- **File**: `prismatic-sig.profile.json`
- **Base Model**: Qwen2.5 Coder 7B
- **Configuration**: Optimized for Elixir/Phoenix development
- **System Prompts**: Full Prismatic SIG personality and expertise

## Installation and Setup

### 1. Install LM Studio
```bash
# Download from official website
open https://lmstudio.ai/

# Or use Homebrew (macOS)
brew install --cask lm-studio
```

### 2. Import Model Profile
1. Open LM Studio
2. Go to Settings → Import Profile
3. Select `models/lm-studio/prismatic-sig.profile.json`
4. Download the base Qwen2.5 Coder 7B model when prompted

### 3. Load Prismatic SIG Configuration
1. Navigate to Chat tab
2. Select "Prismatic SIG" from model dropdown
3. Verify system prompts are loaded correctly
4. Test with a simple query: "Introduce yourself"

## Profile Configuration

### System Prompt Integration
The LM Studio profile includes all Prismatic SIG prompts:
- Core system instructions
- Alpine methodology rules
- SIG persona characteristics
- Output formatting guidelines
- UX/DX principles
- Elixir expertise templates

### Parameter Settings
```json
{
  "temperature": 0.7,
  "top_p": 0.9,
  "top_k": 40,
  "repeat_penalty": 1.1,
  "max_tokens": 1024,
  "context_length": 4096
}
```

### Chat Template
Custom chat template optimized for development workflows:
```
System: [Prismatic SIG system prompts]
User: {user_input}
Assistant: {model_response}
```

## Usage Patterns

### Development Assistance
Use for interactive development sessions:
- Code review and suggestions
- Architecture design discussions
- Debugging complex issues
- Learning new Elixir/Phoenix concepts

### Project Planning
Leverage Alpine methodology for:
- Requirements analysis
- Implementation planning
- Risk assessment
- Progress tracking

## API Integration

### Local API Server
LM Studio can serve models via REST API:

```bash
# Start API server (LM Studio GUI)
# Server runs on http://localhost:1234

# Test API endpoint
curl -X POST http://localhost:1234/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "prismatic-sig",
    "messages": [
      {
        "role": "user",
        "content": "Explain Phoenix contexts"
      }
    ],
    "temperature": 0.7
  }'
```

### Integration with Development Tools
```elixir
# Example: Integrate with Elixir application
defmodule MyApp.LMStudioClient do
  @base_url "http://localhost:1234/v1"
  
  def chat_completion(messages, opts \\ []) do
    payload = %{
      model: "prismatic-sig",
      messages: messages,
      temperature: Keyword.get(opts, :temperature, 0.7),
      max_tokens: Keyword.get(opts, :max_tokens, 1024)
    }
    
    case Req.post("#{@base_url}/chat/completions", json: payload) do
      {:ok, %{body: %{"choices" => [%{"message" => message} | _]}}} ->
        {:ok, message["content"]}
      
      error ->
        {:error, error}
    end
  end
end
```

## Advantages of LM Studio

### User Experience
- **Visual Interface**: Easy model switching and parameter adjustment
- **Chat History**: Persistent conversation history
- **Performance Monitoring**: Real-time GPU/CPU usage
- **Model Comparison**: Side-by-side model testing

### Development Features
- **Syntax Highlighting**: Code blocks properly formatted
- **Export Options**: Save conversations as files
- **Import/Export**: Profile sharing and backup
- **Plugin Support**: Extensible with community plugins

## Comparison with Ollama

| Feature | LM Studio | Ollama |
|---------|-----------|--------|
| **Interface** | GUI + API | CLI + API |
| **Model Management** | Visual browser | Command line |
| **Performance Monitoring** | Built-in graphs | External tools needed |
| **Chat History** | Persistent | Session-based |
| **Profile Management** | Import/Export | Manual configuration |
| **Resource Usage** | Higher (GUI overhead) | Lower (CLI only) |

## Troubleshooting

### Common Issues

**Model not loading**:
- Verify sufficient RAM (8GB+ recommended)
- Check model file integrity
- Restart LM Studio application

**Slow responses**:
- Enable GPU acceleration in settings
- Reduce context length if needed
- Close other resource-intensive applications

**API connection issues**:
- Confirm API server is running
- Check firewall settings
- Verify correct port (default: 1234)

### Performance Optimization

**GPU Settings**:
- Enable GPU layers in model settings
- Adjust GPU memory allocation
- Monitor temperature and throttling

**Memory Management**:
- Set appropriate context length
- Use streaming responses for long outputs
- Clear chat history periodically

## Best Practices

### Model Selection
- Use Prismatic SIG for Elixir/Phoenix development
- Switch to base models for general programming
- Compare models side-by-side for evaluation

### Conversation Management
- Start new conversations for different projects
- Use descriptive conversation titles
- Export important conversations for documentation

### Integration Patterns
- Use API for automated workflows
- Combine with existing development tools
- Create custom profiles for different use cases

---

**Last Updated**: December 19, 2024  
**LM Studio Version**: Compatible with v0.2.x  
**Purpose**: GUI-based model interaction and development assistance