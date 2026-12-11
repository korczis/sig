# Prismatic-SIG Model

## Overview

The **Prismatic-SIG** model is the primary AI agent for the Sig project, built on Qwen2.5 Coder 7B with specialized cognitive architecture and Elixir/Phoenix expertise. This model serves as the foundation for multi-agent development workflows, cognitive reasoning, and advanced system architecture.

## 🎯 Model Specifications

### Base Model
- **Foundation**: Qwen2.5 Coder 7B
- **Specialization**: Cognitive architecture and Elixir development
- **Context Length**: 4096 tokens
- **Parameters**: 7 billion

### Key Capabilities

- **🧠 Cognitive Modeling** - Advanced epistemological frameworks and reasoning
- **⚡ Elixir/Phoenix** - Deep expertise in functional programming and OTP
- **🌊 Broadway Streams** - Stream processing and data pipeline architecture
- **📋 Blackboard Systems** - Multi-agent communication and coordination
- **🔄 Alpine Methodology** - Disciplined development workflow adherence

## 🛠️ Quick Start

### Building the Model

```bash
# Using Justfile (recommended)
just models-build prismatic-sig

# Using Mix tasks
mix models.build prismatic-sig

# Using shell scripts directly
./models/scripts/build.sh prismatic-sig
```

### Testing the Model

```bash
# Quick smoke test
just models-smoke prismatic-sig

# Comprehensive evaluation
just models-eval prismatic-sig

# Interactive testing
ollama run prismatic-sig
```

### Example Interaction

```bash
$ ollama run prismatic-sig "Explain Broadway in Elixir"

Broadway is Elixir's concurrent data processing framework built on top of 
GenStage. It provides:

- **Producers**: Data ingestion from sources (SQS, Kafka, etc.)
- **ProcessorStage**: Message processing with automatic acknowledgment
- **Batchers**: Configurable batching for efficient processing
- **Rate Limiting**: Built-in backpressure and flow control

Key benefits:
1. Automatic scaling based on demand
2. Built-in error handling and dead letter queues  
3. Telemetry integration for observability
4. Pluggable architecture for different data sources

Would you like me to show a specific Broadway pipeline implementation?
```

## 📋 Configuration

### Runtime Parameters

The model uses the following default configuration (see `config.toml`):

- **Temperature**: 0.7 (balanced creativity/consistency)
- **Top-p**: 0.9 (nucleus sampling)
- **Top-k**: 40 (token diversity)
- **Context**: 4096 tokens
- **Max Response**: 1024 tokens

### Custom Stop Tokens

- `<|prismatic|>` - End of Prismatic-specific reasoning
- `<|end_reasoning|>` - Explicit reasoning termination
- Standard chat tokens for conversation flow

### Behavioral Features

- **Reasoning Mode**: Explicit step-by-step problem solving
- **Code Analysis**: Deep technical code understanding
- **Cognitive Modeling**: Psychological and epistemological frameworks
- **Alpine Methodology**: Disciplined development workflow enforcement

## 🔧 Customization

### Modifying Parameters

Edit `config.toml` to adjust model behavior:

```toml
[parameters]
temperature = 0.8  # More creative
top_k = 60         # More diverse
num_predict = 2048 # Longer responses
```

Then rebuild:
```bash
just models-build prismatic-sig --force
```

### Prompt Engineering

The model includes modular prompt templates in the `prompts/` directory:

- **SYSTEM_CORE.md** - Core system instructions
- **ALPINE_RULES.md** - Development methodology
- **SIG_PERSONA.md** - Model personality and behavior
- **OUTPUT_MODES.md** - Response formatting guidelines
- **UI_UX_CANON.md** - User experience principles
- **ELIXIR_DX.md** - Elixir-specific expertise

### Example Prompt Modification

```bash
# Edit system prompts
vim models/prismatic-sig/prompts/SIG_PERSONA.md

# Rebuild model with new prompts
just models-build prismatic-sig --force

# Test changes
just models-smoke prismatic-sig
```

## 🧪 Evaluation and Testing

### Built-in Evaluation

The model includes comprehensive evaluation harnesses:

```bash
# Run full evaluation suite
just models-eval prismatic-sig

# Model-specific smoke tests
./models/prismatic-sig/eval/smoke.sh prismatic-sig

# Contract validation
mix run models/prismatic-sig/eval/contract_check.exs
```

### Evaluation Metrics

The evaluation system tests:

- **Code Understanding** - Elixir/Phoenix comprehension
- **Reasoning Quality** - Logical problem-solving ability
- **System Prompt Adherence** - Behavioral consistency
- **Response Time** - Performance benchmarks
- **Context Handling** - Long conversation management

### Custom Evaluation

Create custom evaluation scenarios:

1. Edit `eval/eval-prompts.md` with new test cases
2. Update `eval/rubric.md` with scoring criteria
3. Run evaluation: `just models-eval prismatic-sig`

## 🚀 Deployment

### Local Development

```bash
# Build and run locally
just models-build prismatic-sig
ollama run prismatic-sig

# Background service
ollama serve &
curl -X POST http://localhost:11434/api/generate \
  -H "Content-Type: application/json" \
  -d '{"model": "prismatic-sig", "prompt": "Hello!"}'
```

### Production Deployment

```bash
# Deploy to staging
just models-deploy prismatic-sig staging

# Deploy to production (requires confirmation)
just models-deploy prismatic-sig production --confirm
```

### Docker Integration

```dockerfile
FROM ollama/ollama:latest
COPY models/prismatic-sig/Modelfile /models/
RUN ollama create prismatic-sig -f /models/Modelfile
EXPOSE 11434
CMD ["ollama", "serve"]
```

## 📊 Performance Characteristics

### Typical Performance

- **Response Time**: 2-5 seconds for 200-token responses
- **Context Processing**: ~100ms per 1000 tokens
- **Memory Usage**: 4-8GB RAM (depending on GPU availability)
- **Throughput**: 10-50 tokens/second (hardware dependent)

### Optimization Tips

1. **GPU Usage**: Ensure CUDA/Metal acceleration for best performance
2. **Context Management**: Keep conversations focused for faster responses
3. **Batch Processing**: Use batch APIs for multiple requests
4. **Memory**: Allocate 8GB+ RAM for optimal performance

## 🔍 Troubleshooting

### Common Issues

**Model not found after build**:
```bash
# Verify model exists
ollama list | grep prismatic-sig

# Rebuild if missing
just models-build prismatic-sig --force
```

**Slow responses**:
- Check GPU availability: `nvidia-smi` or system monitor
- Reduce context length in config.toml
- Increase memory allocation

**Inconsistent behavior**:
- Run evaluation: `just models-eval prismatic-sig`
- Check prompt templates in `prompts/` directory
- Verify config.toml parameters

### Debug Mode

```bash
# Verbose building
./models/scripts/build.sh --verbose prismatic-sig

# Detailed smoke testing  
./models/scripts/smoke.sh --verbose prismatic-sig

# Model information
mix models.info prismatic-sig
```

## 🔗 Related Documentation

- [Models Directory Overview](../README.md)
- [ADR-0012: Models Directory Architecture](../../docs/adrs/adr-0012-models-directory.md)
- [Evaluation Rubric](eval/rubric.md)
- [Prompt Templates](prompts/)

## 📈 Development Roadmap

### Current Version (1.0.0)
- ✅ Basic cognitive architecture
- ✅ Elixir/Phoenix expertise
- ✅ Alpine methodology integration
- ✅ Multi-agent coordination

### Planned Enhancements
- 🔄 Advanced reasoning chains
- 🔄 Enhanced context understanding
- 🔄 Multi-modal capabilities
- 🔄 Performance optimizations

---

**Last Updated**: December 19, 2024  
**Model Version**: 1.0.0  
**Maintainer**: Sig Development Team