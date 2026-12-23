import type { Request } from "./request";

export type UpdateStatus = "idle" | "available" | "ready" | "restarting" | "unavailable";
export type UpdateRequests = { updateStatus: Request<{}, UpdateStatus>; checkForUpdates: Request<{}> };
