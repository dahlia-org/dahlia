import { expect, test } from "bun:test";
import { chmod, mkdir, mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { accountSetup } from "../src/main/account-setup";
import { piLaunch } from "../src/main/pi-launch";
import { piLaunchStore } from "../src/storage/pi-launch";
import { managedPiVersion } from "../src/contract/pi-launch";

async function fixture() {
  const root=await mkdtemp(join(tmpdir(),"dahlia-setup-"));
  const launch=piLaunch(piLaunchStore(root),{
    get:async()=>null,remove:async()=>false,set:async()=>{},
  });
  const actions:string[]=[];
  let installed=false;
  const handlers=accountSetup({launch,
    pi:{managedInstalled:async()=>installed,install:async()=>{actions.push("install");installed=true;}},
    changed:()=>actions.push("Pi"),
  });
  return {root,launch,actions,handlers,async [Symbol.asyncDispose](){await rm(root,{recursive:true,force:true});}};
}

test("Pi setup locates SDK modules without running the CLI",async()=>{
  await using f=await fixture();
  const folder=join(f.root,"pi-coding-agent"),path=join(folder,"cli.js");
  for (const name of ["pi-ai","pi-mcp","pi-coding-agent"]) await mkdir(join(f.root,name));
  await Bun.write(join(folder,"package.json"),JSON.stringify({name:"@earendil-works/pi-coding-agent",version:managedPiVersion,bin:{pi:"cli.js"},main:"sdk.js"}));
  await Bun.write(join(folder,"sdk.js"),"export {}");
  await Bun.write(path,'#!/bin/sh\ntouch "$0.was-run"\nexit 1');
  await chmod(path,0o700);
  await f.launch.handlers.changePiLaunch({revision:"",change:{action:"binary",binary:path}});
  await f.handlers.prepareAccount({});
  expect(await Bun.file(path+".was-run").exists()).toBe(false);
  expect(f.launch.read().binary).toBe(path);
  expect(f.actions).toEqual([]);
});

test("account setup installs only Pi when absent and reuses the managed installation",async()=>{
  await using f=await fixture();
  await f.launch.handlers.changePiLaunch({revision:"",change:{action:"managed",managed:true}});
  await f.handlers.prepareAccount({});
  await f.handlers.prepareAccount({});
  expect(f.actions).toEqual(["install","Pi"]);
  expect(f.launch.read().managed).toBe(true);
});

test("cancel reaches the running installer and a new setup can retry",async()=>{
  await using f=await fixture();
  await f.launch.handlers.changePiLaunch({revision:"",change:{action:"managed",managed:true}});
  const started=Promise.withResolvers<void>();
  let tries=0;
  const handlers=accountSetup({launch:f.launch,changed:()=>f.actions.push("changed"),
    pi:{managedInstalled:async()=>false,install:async signal=>{
      if (tries++) return;
      started.resolve();
      await new Promise<void>(resolve=>signal.addEventListener("abort",()=>resolve(),{once:true}));
    }}});
  const setup=handlers.prepareAccount({});
  await started.promise;
  await handlers.cancelAccount({});
  await expect(Promise.resolve(setup)).rejects.toThrow();
  expect(f.actions).toEqual([]);
  await handlers.prepareAccount({});
  expect(f.actions).toEqual(["changed"]);
});
