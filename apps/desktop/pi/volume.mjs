import { provider } from "./databricks-provider.ts";
import { checkedVolumeChange, volumeHost, VolumeBackups, VolumeError, volumeOwner } from "../src/platform/volume-storage.ts";

const storageId = host=>`dahlia-volume:${host}`;

export async function signOutVolume(runtime,host) {
  await runtime.logout(storageId(host));
  await runtime.settleCredentialWrites();
}

async function client(runtime,host,id,signal) {
  const token=(await runtime.getAuth(id))?.auth.apiKey;
  if (!token) throw new VolumeError("access");
  return (path,init)=>{
    signal.throwIfAborted();
    const headers=new Headers(init?.headers);
    headers.set("Authorization",`Bearer ${token}`);
    return fetch(`https://${host}${path}`,{...init,headers,signal,redirect:"error"});
  };
}

async function change(runtime,host,config,operation,interaction,save) {
  const {namespace,previous}=checkedVolumeChange({host,namespace:operation.namespace,previous:operation.previous});
  if ((config.volume?.key ?? null)!==previous) throw new VolumeError("changed");
  if (namespace===null) {
    await signOutVolume(runtime,host);
    delete config.volume;
    await save();
    return "ok";
  }
  const current=await volumeOwner(await client(runtime,host,host,interaction.signal),config.volume);
  if (!previous) await runtime.login(storageId(host),"oauth",interaction);
  try {
    const account=await volumeOwner(await client(runtime,host,storageId(host),interaction.signal),current);
    config.volume={...account,namespace,key:`volume:${host}:${crypto.randomUUID()}`};
    await runtime.settleCredentialWrites();
    await save();
    return "ok";
  } catch (error) {
    if (!previous) await signOutVolume(runtime,host);
    throw error;
  }
}

export async function volumeOperation(runtime,host,config,operation,interaction,save) {
  const id=storageId(host);
  const native=provider(id,{origin:`https://${host}`,client:{clientId:"databricks-cli",scopes:"files unity-catalog offline_access"}});
  runtime.registerNativeProvider(native);
  try {
    if (operation.action==="change") return await change(runtime,host,config,operation,interaction,save);
    const {location,action,path,file}=operation;
    if (volumeHost(location)!==host || config.volume?.key!==location) throw new VolumeError("changed");
    const {signal}=interaction;
    await volumeOwner(await client(runtime,host,host,signal),config.volume);
    const backups=new VolumeBackups(config.volume,await client(runtime,host,id,signal),signal);
    switch (action) {
      case "list": return await backups.list();
      case "upload": await backups.upload(file,path); break;
      case "download": await backups.download(file,path); break;
      case "remove": await backups.remove(file); break;
      default: throw new VolumeError("changed");
    }
    return "ok";
  } catch (error) {
    return error instanceof VolumeError ? error.code : "failed";
  }
}
