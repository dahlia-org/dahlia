import type { Model } from "../contract/provider";

export function modelDisplayName({model,name,service}:Pick<Model,"model"|"name"|"service">) {
  if (service) model=service.split(".").at(-1)!;
  const slug=model.replace(/^system\.ai\./,"");
  const label=name?.trim();
  if (label && label!==model && label!==slug) return label;
  if (!/^(?:claude|gpt|gemini|glm|kimi)-[a-z0-9.-]+$/i.test(slug)) return model;
  const versioned=slug.replace(/^([a-z]+-(?:[a-z]+-)?k?\d{1,2})-(\d{1,2})(?=-|$)/i,"$1.$2");
  return versioned.split("-").map(part=>{
    if (/^(?:gpt|glm)$/i.test(part)) return part.toUpperCase();
    return part.charAt(0).toUpperCase()+part.slice(1);
  }).join(" ");
}
