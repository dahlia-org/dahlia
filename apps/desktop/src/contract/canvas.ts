export const exampleCanvas = {
  apiVersion:"canvas/v1", kind:"canvas", name:"Plan",
  nodes:[{id:"topic",type:"card",title:"Topic"},{id:"action",type:"card",title:"Action"}],
  edges:[{id:"next",from:"topic",to:"action"}],
};

export type CanvasRender = {source:string;crop?:string;format:"png"|"jpeg"|"webp"};
export type CanvasImage = {width:number;height:number;mimeType:string;data:string};

export function canvasData(body:string) {
  if (new TextEncoder().encode(body).length>1_048_576) throw new Error("Canvas は 1 MiB 以内にしてください。");
  const input = JSON.parse(body);
  const {nodes,groups=[],edges=[]} = input ?? {};
  if (input?.apiVersion!=="canvas/v1" || input.kind!=="canvas" || typeof input.name!=="string" ||
      !Array.isArray(nodes) || !Array.isArray(groups) || !Array.isArray(edges) || nodes.length+groups.length>200 || edges.length>400) {
    throw new Error("canvas/v1 のデータを指定してください。");
  }
  const node_ids = nodes.map(node=>node?.id), group_ids = groups.map(group=>group?.id);
  const ids = new Set([...node_ids,...group_ids]);
  if (ids.size!==nodes.length+groups.length || [...ids].some(id=>typeof id!=="string" || !id.trim())) {
    throw new Error("各ノードとグループに固有の ID を指定してください。");
  }
  return {input,node_ids,group_ids};
}

export function canvasSource(body:string) {
  const {input}=canvasData(body.trim().replace(/^```(?:json)?\s*\n([\s\S]*)\n```$/i,"$1"));
  const source=JSON.stringify(input,null,2);
  return new TextEncoder().encode(source).length<=1_048_576 ? source : JSON.stringify(input);
}
