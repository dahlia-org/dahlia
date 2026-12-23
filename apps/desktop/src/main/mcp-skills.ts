import { mcpSkillNames, type McpSkillName } from "../contract/mcp-skills";
import { bundledSkills } from "./bundled-skills/catalog";

const root = "skill://dahlia/";
const legacyRoot = "skill://dahlia-bun/";
const mimeType = "text/markdown";

function skill(name: McpSkillName) {
  const source = bundledSkills[name];
  const prefix = `${root}${name}/`;
  const description = source["SKILL.md"]?.match(/^description: (.+)$/m)?.[1];
  if (!description || !source["SKILL.md"]?.startsWith(`---\nname: ${name}\n`)) throw new Error(`Invalid bundled skill: ${name}`);
  const files = Object.keys(source).sort().map(path => {
    const uri = prefix + path, text = source[path]!;
    return {
      manifest: { uri, digest: `sha256:${Bun.SHA256.hash(text, "hex")}`, size: Buffer.byteLength(text) },
      resource: path === "SKILL.md" ? { uri, name, description, mimeType } : { uri, name: `${name}/${path}`, mimeType },
      content: { uri, mimeType, text },
    };
  });
  const entry = { uri: prefix + "SKILL.md", frontmatter: { name, description }, resources: files.map(file => file.manifest) };
  return { entry, files };
}

const bundled = mcpSkillNames("write").map(skill);

function catalog(access: "read" | "write") {
  const names = mcpSkillNames(access);
  const skills = bundled.filter(item => names.includes(item.entry.frontmatter.name));
  const entries = skills.map(item => item.entry);
  const files = skills.flatMap(item => item.files);
  const resources = files.map(file => file.resource);
  const contents = new Map(files.map(file => [file.content.uri, file.content]));
  return {
    entries, resources, instructions: ["Dahlia Bun workflow guides (read with resources/read):", ...entries.map(entry => entry.uri)].join("\n"),
    get(uri: unknown) {
      const key = canonical(uri);
      return entries.find(entry => entry.uri === key);
    },
    read(uri: unknown) {
      const file = contents.get(canonical(uri));
      return file && file.uri !== uri ? { ...file, uri } : file;
    },
  };
}

function canonical(uri: unknown) {
  if (typeof uri !== "string") return "";
  return uri.startsWith(legacyRoot) ? root + uri.slice(legacyRoot.length) : uri;
}

const reading = catalog("read");
const editing = catalog("write");

export function mcpSkills(write: boolean) {
  return write ? editing : reading;
}
