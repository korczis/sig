+++
title = "Models Directory"
description = "Local model assets, configurations, and evaluation harnesses for the Sig project"
weight = 10
template = "docs-section.html"

[extra]
lead = "Comprehensive model management system with built-in evaluation, deployment, and quality assurance capabilities."
+++

# Models Directory

Welcome to the Sig project's model management system. This directory contains all local model assets, configurations, prompt templates, and evaluation harnesses.

## 🏗️ Architecture Overview

The models directory follows a systematic approach to AI model management:

- **Centralized Asset Management** - All model configurations in one location
- **Built-in Evaluation** - Quality assurance and validation harnesses
- **Documentation Integration** - Comprehensive documentation for each model
- **Multi-Platform Support** - Ollama, LM Studio, and custom deployment targets

## 📋 Available Models

### Primary Models

- **[prismatic-sig](prismatic-sig/README.md)** - Primary Sig model based on Qwen2.5 Coder 7B
- **[qwen2.5](qwen2.5/README.md)** - Base model variants for experimentation

### Platform Integrations

- **[lm-studio](lm-studio/README.md)** - LM Studio deployment profiles

## 🛠️ Quick Start

### Building Models

```bash
# Build the primary Sig model
just models-build prismatic-sig

# Or use Mix directly
mix models.build prismatic-sig
```

### Testing Models

```bash
# Run smoke tests
just models-smoke prismatic-sig

# Full evaluation harness
just models-eval prismatic-sig
```

### Deployment

```bash
# Deploy to development environment
just models-deploy prismatic-sig dev

# Deploy to production
just models-deploy prismatic-sig prod --confirm
```

## 📊 Model Management

Each model includes:

- **Configuration** (`config.toml`) - Runtime tunables and parameters
- **Prompts** (`prompts/`) - Modular prompt template library
- **Evaluation** (`eval/`) - Quality assurance and validation
- **Examples** (`examples/`) - Usage demonstrations
- **Documentation** (`README.md`) - Comprehensive model guide

## 🔧 Development Tools

### Mix Tasks

- `mix models.build <target>` - Build model from configuration
- `mix models.smoke <target>` - Execute smoke tests
- `mix models.eval <target>` - Run evaluation harness
- `mix models.list` - List available models
- `mix models.info <target>` - Display model information

### Shell Scripts

- `scripts/build.sh` - Automated model building
- `scripts/smoke.sh` - Rapid validation testing

## 📚 Documentation

For detailed information about specific models, see their individual README files:

- [Prismatic-SIG Model Guide](prismatic-sig/README.md)
- [Base Model Variants](qwen2.5/README.md)
- [LM Studio Integration](lm-studio/README.md)

## 🚀 Next Steps

1. **Explore Models** - Review available model configurations
2. **Build and Test** - Use provided tooling to build and validate models
3. **Customize Prompts** - Modify prompt templates for specific use cases
4. **Run Evaluations** - Execute comprehensive quality assessments

---

For architecture details, see [ADR-0012: Models Directory Architecture](../docs/adrs/adr-0012-models-directory.md).