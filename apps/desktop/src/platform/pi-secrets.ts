function secrets(service:string) {
  return {
    get: (name: string) => Bun.secrets.get({service, name}),
    set: (name: string, value: string) => Bun.secrets.set({service, name, value}),
    remove: (name: string) => Bun.secrets.delete({service, name}),
  };
}

export function piSecrets(root: string) {
  return secrets(`local.dahlia.electrobun.environment.${Bun.CryptoHasher.hash("sha256", root, "hex")}`);
}

export type ModelKeys = {
  accounts():Promise<string[]>;
  get(provider:string):Promise<string|null>;
  set(provider:string,key:string):Promise<void>;
  remove(provider:string):Promise<boolean>;
};

export function modelKeyService(profile?:string) {
  return profile ? `local.dahlia.electrobun.pi.dev.${profile}` : "local.dahlia.electrobun.pi";
}

export function modelKeys(helper:string,profile?:string):ModelKeys {
  return {
    ...secrets(modelKeyService(profile)),
    async accounts() {
      const child=Bun.spawn([helper,"model-key-accounts",...(profile ? [profile] : [])],{stdin:"ignore",stdout:"pipe",stderr:"ignore",signal:AbortSignal.timeout(10_000)});
      const [code,names]=await Promise.all([child.exited,new Response(child.stdout).json()]);
      if (code!==0 || !Array.isArray(names) || names.some(name=>typeof name!=="string")) throw new Error("キーチェーンを確認できません。");
      return names;
    },
  };
}
