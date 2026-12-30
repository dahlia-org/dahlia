import catalog from "../../pi/databricks-models.json";
import manifest from "../../pi/package.json";

export const piSdkVersion = manifest.dependencies["@earendil-works/pi-coding-agent"];

export function supportsPiModel(service:string,apis?:string[]) {
  const name=service.split(".").at(-1)!;
  return catalog.templates.some(template=>template.gatewayApi && (!apis || apis.includes(template.gatewayApi)) &&
    new Bun.Glob(template.match).match(name));
}
