# ADR-0034: Complete UI Rebuild - TypeScript + Flowbite Architecture

**Status:** In Progress  
**Date:** 2024-12-28  
**Supersedes:** ADR-0033  
**Superseded by:** N/A  

## Summary

Complete rebuild of the user interface from scratch using modern TypeScript, latest Flowbite components, and compatible Tailwind CSS version. Replace legacy JavaScript with TypeScript architecture and implement a professional landing page experience.

## Context

Following the successful removal of Daisy UI (ADR-0033), the current UI architecture presents several opportunities for modernization and improvement:

### Current State Assessment
- **Legacy JavaScript**: `app.js` using outdated patterns and lack of type safety
- **Limited Component System**: Basic UI components without modern design patterns
- **Inconsistent User Experience**: No cohesive landing page or navigation flow
- **Development Experience**: Missing TypeScript benefits for maintainability and IDE support
- **Design System Gap**: No comprehensive component library integration

### Strategic Requirements
- **Professional Appearance**: Create compelling landing page for Prismatic platform
- **Type Safety**: Implement TypeScript for better development experience and error prevention
- **Modern Components**: Leverage latest Flowbite component library for consistent UI/UX
- **Performance**: Optimize bundle size and loading performance
- **Maintainability**: Establish scalable frontend architecture patterns

## Decision

**Implement complete UI rebuild** with the following modern technology stack:

### 1. TypeScript Migration
- Replace `assets/js/app.js` with `assets/ts/app.ts`
- Implement proper type definitions and interfaces
- Add TypeScript compilation pipeline to build process
- Enable strict type checking for enhanced development experience

### 2. Flowbite Integration
- Upgrade to latest compatible Flowbite version
- Implement comprehensive component system using Flowbite patterns
- Leverage Flowbite's design tokens and component library
- Maintain consistency with Tailwind CSS utility-first approach

### 3. Landing Page Architecture
- Design professional landing page showcasing Prismatic capabilities
- Implement responsive navigation and hero sections
- Add feature showcases and call-to-action elements
- Create seamless transition to application interface

### 4. Build System Updates
- Configure TypeScript compilation in asset pipeline
- Update `package.json` with modern tooling dependencies
- Implement source maps for development debugging
- Optimize production builds for performance

## Implementation Plan

### Phase 1: Foundation Setup
```
1. Configure TypeScript compiler and toolchain
2. Update package.json with Flowbite and TypeScript dependencies
3. Create TypeScript project structure and configuration
4. Migrate existing JavaScript functionality to TypeScript
```

### Phase 2: Component System
```
1. Implement Flowbite component integration patterns
2. Create type-safe component interfaces
3. Build reusable UI component library
4. Update Phoenix LiveView components to work with new frontend
```

### Phase 3: Landing Page Development
```
1. Design modern landing page layout
2. Implement hero section with Prismatic branding
3. Add feature showcases and product demonstrations
4. Create responsive navigation and mobile experience
```

### Phase 4: Integration & Testing
```
1. Integrate new frontend with existing Phoenix application
2. Test LiveView compatibility and real-time features
3. Optimize performance and bundle size
4. Validate cross-browser compatibility
```

## Technical Specifications

### File Structure Migration
```
assets/
├── ts/                    # New TypeScript source
│   ├── app.ts            # Main application entry point
│   ├── components/       # UI component logic
│   ├── services/         # Business logic services
│   ├── types/            # Type definitions
│   └── utils/            # Utility functions
├── css/
│   └── app.css           # Enhanced with Flowbite styles
└── package.json          # Updated dependencies
```

### Technology Stack
- **TypeScript 5.x**: Modern type-safe JavaScript
- **Flowbite 2.x**: Latest component library
- **Tailwind CSS 3.x**: Compatible utility framework
- **Phoenix LiveView**: Preserved real-time capabilities
- **Modern ES Modules**: Tree-shaking and optimal bundling

### Component Architecture
- Type-safe component interfaces
- Flowbite integration patterns
- LiveView compatibility layer
- Responsive design system
- Accessibility compliance

## Consequences

### Positive Impacts
✅ **Type Safety**: Enhanced development experience with compile-time error detection  
✅ **Modern UI/UX**: Professional appearance with latest Flowbite components  
✅ **Developer Experience**: Better IDE support, autocompletion, and refactoring  
✅ **Maintainability**: Structured codebase with clear interfaces and patterns  
✅ **Performance**: Optimized bundles with tree-shaking and modern tooling  
✅ **User Experience**: Cohesive landing page and improved navigation flows  
✅ **Scalability**: Foundation for future feature development and team growth  

### Trade-offs and Considerations
⚠️ **Migration Effort**: Significant initial development time for complete rebuild  
⚠️ **Learning Curve**: Team familiarity with TypeScript and Flowbite patterns  
⚠️ **Build Complexity**: Additional compilation step and toolchain management  
⚠️ **Bundle Size**: Potential increase due to TypeScript and component library  

### Risk Mitigation
- Incremental rollout with feature flags for gradual transition
- Comprehensive testing suite to prevent regression issues
- Documentation and training materials for development team
- Performance monitoring to ensure bundle size optimization

## Success Criteria

### Development Metrics
- ✅ TypeScript compilation without errors
- ✅ All existing functionality preserved
- ✅ Improved development build times
- ✅ Enhanced IDE support and developer productivity

### User Experience Metrics
- 🎯 Professional landing page with clear value proposition
- 🎯 Responsive design across all device types
- 🎯 Improved navigation and user flow
- 🎯 Maintained real-time features and LiveView integration

### Technical Metrics
- 🎯 Bundle size optimization (target: <20% increase over baseline)
- 🎯 TypeScript coverage >95%
- 🎯 Accessibility compliance (WCAG 2.1)
- 🎯 Cross-browser compatibility (modern browsers)

## Related ADRs
- **ADR-0016**: Prismatic UI Architecture (foundational decisions)
- **ADR-0031**: Frontend Conventions Governance (coding standards)
- **ADR-0033**: Daisy UI Removal (previous UI modernization)

## Future Considerations
- Progressive Web App (PWA) capabilities
- Advanced TypeScript features (strict mode, decorators)
- Component testing with modern testing frameworks
- Design system documentation and Storybook integration
- Micro-frontend architecture for modular development

---
**Decision Authority:** Architecture Team  
**Implementation Status:** In Progress  
**Next Milestone:** Foundation Setup Complete (Week 1)  
**Target Completion:** Q1 2025

## Amendment (2026-12-10)

The asset build is Tailwind CSS v4 with Flowbite 4, and the JavaScript packages install with
Yarn:

- `assets/css/app.css` is a Tailwind v4 entry (`@import "tailwindcss"`, `@plugin
  "flowbite/plugin"`, `@source` on `lib/`, `assets/js/` and Flowbite). Its `@theme` carries the
  palette and fonts of the former `tailwind.config.js`, which is gone, plus the Tailwind v3
  values of the scales v4 renamed, so the existing markup keeps its look.
- `assets/package.json` declares `flowbite ^4` (Flowbite 3 and later need Tailwind v4);
  `assets/yarn.lock` pins it. `yarn --cwd assets install --frozen-lockfile` runs before
  `mix assets.build`, in both Dockerfiles and in CI. Phoenix and LiveView JavaScript still come
  from `deps/`.
- `mix assets.build` bundles `assets/js/app.js`. The TypeScript migration above has not
  happened: the `assets/ts/` tree, its `tsconfig.json`, ESLint and Prettier configuration and
  `TYPESCRIPT_ARCHITECTURE.md` were part of no build, failed their own type check and lint, and
  were deleted as a dead surface on 2026-12-11. A TypeScript migration starts again from
  `assets/js/` and adds its build step in the same change.

The decision above is unchanged.
