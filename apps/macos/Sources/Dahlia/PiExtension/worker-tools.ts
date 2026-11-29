// The tool-name patterns an agent denied its workers (`*` matches anything), the same rule as `AgentWorkerTools.isDenied`.
// Dahlia leaves whole tools and servers out of `--tools`; this blocks the rest, such as `mcp__slack__post_*`.
export function deniedToolPattern(name: string, patterns: string[]): string | undefined {
  return patterns.find((pattern) => {
    const source = pattern.split("*").map((part) => part.replace(/[.+?^${}()|[\]\\]/g, "\\$&")).join(".*");
    return new RegExp(`^${source}$`, "s").test(name);
  });
}
