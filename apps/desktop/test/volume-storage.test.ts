import { expect, test } from "bun:test";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { checkedVolumeChange, volumeDirectory, volumeHost, volumeNamespace, type VolumeLocation } from "../src/contract/volume";
import { PiVolumes } from "../src/platform/pi-volumes";
import { VolumeBackups, volumeOwner } from "../src/platform/volume-storage";

const host="test.cloud.databricks.com";
const location:VolumeLocation={key:`volume:${host}:${crypto.randomUUID()}`,namespace:"demo.notes",userId:"930",owner:"fixture@example.com"};
const user={id:"930",userName:"Fixture@example.com",active:true};
const volume={volume_type:"MANAGED",owner:location.owner};
const generation=`1730462400000-${crypto.randomUUID()}`;
const directory="/Volumes/demo/notes/user_data_930/backup";
const archive=`${directory}/${generation}.tar.gz`;
const identity="/api/2.0/preview/scim/v2/Me";
const volumes="/api/2.1/unity-catalog/volumes";
const details=`${volumes}/demo.notes.user_data_930`;
const listing=`/api/2.0/fs/directories${directory}`;
const target=`/api/2.0/fs/files${archive}`;

function fixture(...responses:unknown[]) {
  const calls:string[]=[];
  const requests:RequestInit[]=[];
  const controller=new AbortController();
  const backups=new VolumeBackups(location,async(path,init={})=>{
    calls.push(`${init.method ?? "GET"} ${path}`);
    requests.push(init);
    if (!responses.length) throw new Error(`Unexpected request: ${path}`);
    const response=responses.shift();
    return response instanceof Response ? response : Response.json(response);
  },controller.signal);
  return {backups,calls,requests,controller};
}

test("a storage change accepts one catalog.schema and a registration for that workspace only",()=>{
  expect(volumeDirectory(location)).toBe(directory);
  expect(volumeHost(location.key)).toBe(host);
  expect(volumeNamespace(" team.ノート ")).toEqual({catalog:"team",schema:"ノート"});
  for (const value of ["","org",".s","a.","a.b.c","a.b/other","a.%2f","a.b?x","a.\u202eb","a.\0","a.`b`",`a.${"b".repeat(256)}`]) {
    expect(volumeNamespace(value)).toBeUndefined();
  }
  for (const key of ["drive",`volume:${host}:note`,`${location.key}:1`,location.key.replace(host,"other.example.org")]) expect(volumeHost(key)).toBeUndefined();
  expect(()=>checkedVolumeChange({host,namespace:null,previous:null})).toThrow();
  expect(()=>checkedVolumeChange({host:`other.${host.slice(5)}`,previous:location.key,namespace:null})).toThrow();
  expect(checkedVolumeChange({host,namespace:" team.notes ",previous:null}).namespace).toBe("team.notes");
});

test("inactive, unrelated or ambiguous owners cannot read or change any files",async()=>{
  for (const changes of [{active:false},{id:"931"},{id:"x"},{userName:"elsewhere"},{userName:null}]) {
    const {backups,calls}=fixture({...user,...changes});
    await expect(backups.remove(generation)).rejects.toThrow("account");
    expect(calls).toEqual([`GET ${identity}`]);
  }
  expect(await volumeOwner(async()=>Response.json({...user,id:"930@fixture"}),location)).toEqual({userId:"930",owner:user.userName});
  for (const changes of [{owner:"another"},{volume_type:"EXTERNAL"},{owner:undefined}]) {
    const {backups,calls}=fixture(user,{...volume,...changes});
    await expect(backups.list()).rejects.toThrow("owner");
    expect(calls).toEqual([`GET ${identity}`,`GET ${details}`]);
  }
  await expect(fixture(user,new Response(null,{status:403})).backups.list()).rejects.toThrow("access");
});

test("reads never provision a missing volume; listings only return unique direct generations",async()=>{
  const missing=fixture(user,new Response(null,{status:404}));
  expect(await missing.backups.list()).toEqual([]);
  expect(missing.calls).toEqual([`GET ${identity}`,`GET ${details}`]);
  const entries=[null,{}, {path:archive}, {path:archive.replace(directory,"/Volumes/demo/other")}, {path:`${directory}/nested/${generation}.tar.gz`},
    {path:`${directory}/other.tar.gz`},{path:archive.replace("1730","1731"),is_directory:true}];
  const found=fixture(user,volume,{contents:entries,next_page_token:"cursor/1="},{contents:[{path:archive}]});
  expect(await found.backups.list()).toEqual([{id:generation,name:`${generation}.tar.gz`}]);
  expect(found.calls.slice(2)).toEqual([`GET ${listing}`,`GET ${listing}?page_token=cursor%2F1%3D`]);
  const repeated=fixture(user,volume,{next_page_token:"1"},{next_page_token:"1"});
  await expect(repeated.backups.list()).rejects.toThrow("転送");
});

test("initial send rechecks a creation race, never overwrites, and downloads only listed archives",async()=>{
  const root=mkdtempSync(join(tmpdir(),"dahlia-volume-"));
  try {
    const path=join(root,"source");
    await Bun.write(path,"example");
    const absent=()=>new Response(null,{status:404});
    const conflict=()=>new Response(null,{status:409});
    const created=fixture(user,absent(),conflict(),volume,{},{});
    await created.backups.upload(generation,path);
    expect(created.calls).toEqual([`GET ${identity}`,`GET ${details}`,`POST ${volumes}`,`GET ${details}`,`PUT ${listing}`,`PUT ${target}?overwrite=false`]);
    expect(JSON.parse(String(created.requests[2]!.body))).toEqual({catalog_name:"demo",schema_name:"notes",name:"user_data_930",volume_type:"MANAGED"});
    expect(created.requests.every(init=>init.signal===created.controller.signal && init.redirect==="error")).toBeTrue();
    expect(await (created.requests.at(-1)!.body as Blob).text()).toBe("example");
    await expect(fixture(user,absent(),conflict(),{...volume,owner:"another"}).backups.upload(generation,path)).rejects.toThrow("owner");
    await expect(fixture(user,volume,{},conflict()).backups.upload(generation,path)).rejects.toThrow("duplicate");
    const contents=[{path:archive}];
    const found=fixture(user,volume,{contents},new Response("backup"),user,volume,{contents},{});
    const saved=join(root,"saved");
    await found.backups.download(generation,saved);
    expect(await Bun.file(saved).text()).toBe("backup");
    await found.backups.remove(generation);
    expect(found.calls[3]).toBe(`GET ${target}`);
    expect(found.calls.slice(4)).toEqual([`GET ${identity}`,`GET ${details}`,`GET ${listing}`,`DELETE ${target}`]);
    await expect(fixture(user,volume,{}).backups.download(generation,saved)).rejects.toThrow("missing");
    await expect(fixture().backups.remove("../other")).rejects.toThrow("missing");
  } finally { rmSync(root,{recursive:true,force:true}); }
});

test("the Pi bridge discards stale results, honors cancellation, and checks stored account bindings",async()=>{
  const pending=Promise.withResolvers<unknown>();
  const bridge=new PiVolumes(()=>pending.promise,()=>()=>{},async()=>true);
  const result=bridge.backups(location.key,new AbortController().signal).list();
  bridge.invalidate();
  pending.resolve([]);
  await expect(result).rejects.toThrow();
  const interrupted=fixture(user,volume,{});
  const listing=interrupted.backups.list();
  interrupted.controller.abort();
  await expect(listing).rejects.toThrow();
  expect(interrupted.calls).toEqual([`GET ${identity}`]);
  const invalid=new PiVolumes(async()=>[{host:"different.cloud.databricks.com",volume:location}],()=>()=>{},async()=>true);
  await expect(invalid.accounts()).rejects.toThrow("変更");
});
