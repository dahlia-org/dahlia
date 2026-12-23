import type { Request } from "./request";

export type FilePermission = "read" | "write";
export type FileLocation = {
  id: string;
  path: string;
  directory: boolean;
  working: boolean;
  permission: FilePermission;
};

export type ChatFileRequests = {
  chatFileLocations: Request<{}, FileLocation[]>;
  chooseChatLocation: Request<{working: boolean}, FileLocation[]>;
  changeChatLocation: Request<{id: string; permission: FilePermission | "remove"}, FileLocation[]>;
};

export type FileReview = {kind: "file"; path: string} & (
  | {action: "list"; entries: string[]; more: boolean}
  | {action: "read"; body: string}
  | {action: "create"; body: string}
  | {action: "replace"; before: string; body: string}
);

export const fileLocationLimit = 16;
export const fileByteLimit = 64 * 1024;

export function locationAlias(location: FileLocation) {
  return location.working ? "work" : `file_${location.id.slice(0, 8)}`;
}
