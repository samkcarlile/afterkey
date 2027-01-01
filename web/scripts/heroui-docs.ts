import { Glob } from "bun";

const root = new URL("../node_modules/@heroui/", import.meta.url);
const declarations = new URL("react/dist/components/", root);
const normalize = (name: string) => name.toLowerCase().replaceAll("-", "");

export function components(query = "") {
  return [...new Glob("*/index.d.ts").scanSync(declarations.pathname)]
    .map((file) => file.split("/")[0] ?? "")
    .filter((name) => normalize(name).includes(normalize(query)))
    .sort();
}

export async function show(query: string) {
  const match = components(query).find((name) => normalize(name) === normalize(query));
  if (!match) throw new Error("Unknown component. Run bun run heroui-docs list");
  const files = [
    ...new Glob(`react/dist/components/${match}/*.d.ts`).scanSync(root.pathname),
    ...new Glob(`styles/dist/components/${match}/*.styles.d.ts`).scanSync(root.pathname),
  ].sort();
  return (
    await Promise.all(
      files.map(async (path) => `// ${path}\n${await Bun.file(new URL(path, root)).text()}`),
    )
  ).join("\n");
}

if (import.meta.main) {
  const [command = "list", query = ""] = Bun.argv.slice(2);
  if (command === "show") console.log(await show(query));
  else if (command === "list" || command === "search") console.log(components(query).join("\n"));
  else throw new Error("Expected list, search <query> or show <Component>");
}
