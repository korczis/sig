# Qwen2.5 Base Models

## Overview

This directory contains base Qwen2.5 model configurations for experimentation and comparison testing. These models provide the foundation that the Prismatic SIG model builds upon.

## Available Models

### Qwen2.5 Coder 7B (Base)
- **Base Model**: qwen2.5-coder:7b
- **Purpose**: Code generation and programming assistance
- **Configuration**: Minimal customization for baseline comparison
- **Use Cases**: 
  - Performance benchmarking against Prismatic SIG
  - A/B testing different prompt strategies
  - Fallback model for basic code assistance

## Building Base Models

```bash
# Build the base Qwen2.5 model
just models-build qwen2.5

# Test the base model
just models-smoke qwen2.5

# Compare with Prismatic SIG
ollama run qwen2.5 "Explain GenServer in Elixir"
ollama run prismatic-sig "Explain GenServer in Elixir"
```

## Configuration

The base models use minimal configuration:
- Temperature: 0.7 (balanced creativity/consistency)
- Top-p: 0.9 (nucleus sampling)
- Top-k: 40 (token diversity)
- No custom system prompts
- No specialized behavioral training

## Comparison with Prismatic SIG

| Aspect | Qwen2.5 Base | Prismatic SIG |
|--------|--------------|---------------|
| **System Prompts** | None | Comprehensive cognitive architecture |
| **Behavioral Consistency** | Standard | Alpine methodology adherence |
| **Domain Expertise** | General coding | Elixir/Phoenix specialized |
| **Reasoning Style** | Direct | Systematic, evidence-based |
| **Response Structure** | Variable | Structured, educational |

## Experimental Use Cases

### 1. Performance Benchmarking
```bash
# Time comparison for same query
time ollama run qwen2.5 "Design a Phoenix LiveView for user management"
time ollama run prismatic-sig "Design a Phoenix LiveView for user management"
```

### 2. Response Quality Analysis
Compare response quality across different prompt styles:
- Technical accuracy
- Explanation clarity  
- Code completeness
- Best practices adherence

### 3. Prompt Engineering Research
Test different prompting strategies:
- Zero-shot vs few-shot examples
- Different instruction formats
- Varying context lengths

## Model Variants

### Future Additions
The following base model variants may be added:
- **qwen2.5:14b** - Larger parameter count for comparison
- **qwen2.5-coder:32b** - Maximum size for capability testing
- **qwen2.5-math** - Specialized mathematical reasoning
- **qwen2.5-instruct** - General instruction following

## Usage Guidelines

### When to Use Base Models
- **Research and Development**: Testing new prompt strategies
- **Performance Baseline**: Measuring improvement from customization
- **Fallback Scenarios**: When specialized models are unavailable
- **Resource Constraints**: Lower memory requirements

### When NOT to Use Base Models
- **Production Systems**: Lack specialized prompts and behavior
- **Educational Content**: Less structured explanations
- **Domain-Specific Tasks**: Missing specialized knowledge
- **Consistency Requirements**: Variable response patterns

## Development Workflow

### Testing New Features
1. Implement changes in base model first
2. Validate basic functionality
3. Port to Prismatic SIG with specialized prompts
4. Compare performance and behavior

### Evaluation Process
```bash
# Run evaluation on both models
mix models.eval qwen2.5
mix models.eval prismatic-sig

# Compare results
mix models.compare qwen2.5 prismatic-sig
```

## Configuration Files

### Modelfile Structure
```dockerfile
FROM qwen2.5-coder:7b

# Minimal configuration
PARAMETER temperature 0.7
PARAMETER top_p 0.9
PARAMETER top_k 40

# No system prompts for baseline comparison
```

### Custom Variants
Create custom variants by copying and modifying the Modelfile:
```bash
cp models/qwen2.5/Modelfile models/qwen2.5-experiment/Modelfile
# Edit the new Modelfile
just models-build qwen2.5-experiment
```

## Maintenance

### Updates
- Keep base models synchronized with upstream releases
- Document any configuration changes
- Maintain compatibility with evaluation harnesses

### Cleanup
```bash
# Remove unused base model variants
ollama rm qwen2.5-old-version

# Clean up experimental models
ollama list | grep experiment | xargs -I {} ollama rm {}
```

---

**Last Updated**: December 19, 2024  
**Base Model Version**: Qwen2.5 Coder 7B  
**Purpose**: Experimentation and baseline comparison