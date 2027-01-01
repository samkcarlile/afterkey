---
name: heroui-examples
description: Use when creating or substantially changing workbench controls and layouts with HeroUI v3.
---

# Workbench UI

1. Inspect the closest workbench control and its behavior in the browser. Review `src/theme.css` and `src/app/providers.tsx`.
2. From web run `bun run heroui-docs search button`, `bun run heroui-docs list` or `bun run heroui-docs show Button`. These read installed component types and style variants. Inspect inherited React Aria types in node_modules for omitted props.
3. Use HeroUI's compound parts, onPress, isDisabled and isPending. Give icon controls accessible names. Keep the primary action distinct and use quieter variants for secondary actions. For example, inside a labeled Toolbar use the following control pattern.

```tsx
<Button size="sm" variant="ghost" isIconOnly aria-label="Play" isDisabled={!ready} onPress={play}>
  <FiPlay aria-hidden />
</Button>
```

4. Use Tailwind utilities with HeroUI tokens such as bg-surface and text-muted. Define music-specific colors centrally and use the same values in canvas drawing and legends. Keep controls compact and preserve timeline space. Provide keyboard access and visible focus.
5. Run checks in web/AGENTS.md and inspect the empty, loaded, pending, error and focused states. For transport changes use a synthetic reference with repeated notes and compare cursor position across seeks, source switches and loop boundaries.
