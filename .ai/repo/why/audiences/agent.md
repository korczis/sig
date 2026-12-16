---
schema: audience/v1
id: agent
kind: audience
title: An AI agent that asks SIG on someone's behalf
short_title: Agents
summary: An MCP client or a browser agent that asks SIG for records, answers or explanations, bounded by the audience its session declares.
workflow: It connects through sig mcp or the page's WebMCP tools, calls read-only tools, and is refused anything its declared audience may not see.
status: draft
weight: 50
tags: [mcp, webmcp]
---

No agent can widen its session's audience, write, or grant anything.
