export const viewRequestTimeoutMs=300_000;

export type Request<Params, Result = void> = { params: Params; response: Result };

type Requests = Record<string, Request<unknown, unknown>>;

export type Handlers<Schema extends Requests> = {
  [Key in keyof Schema]: (params: Schema[Key]["params"]) => Schema[Key]["response"] | Promise<Schema[Key]["response"]>;
};

export type RequestClient<Schema extends Requests> = {
  [Key in keyof Schema]: (params: Schema[Key]["params"]) => Promise<Schema[Key]["response"]>;
};
