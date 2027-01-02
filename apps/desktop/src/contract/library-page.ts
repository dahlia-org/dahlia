import type { Filter, ImageHit, LibraryResults, ProjectHit, SearchHit, SearchPage, SidebarOffsets } from "./library";
import type { Request } from "./request";

export type LibrarySlot = "directory" | "search";
type Subscription = {slot: LibrarySlot; token: string};
type Patch<T> = {items:T[]; order?:string[]; more:boolean};
export type LibraryUpdate =
  | {version:number; snapshot:LibraryResults}
  | {version:number; base:number; meetings?:Patch<SearchHit>; images?:Patch<ImageHit>; projects?:Patch<ProjectHit>};

export type LibraryPageRequests = {
  readLibraryPage: Request<Subscription & {filter:Filter & SidebarOffsets; version:number}, LibraryUpdate | null>;
  releaseLibraryPage: Request<Subscription>;
};

// Order also specifies removals and page-boundary replacements.
function diff<T extends object>(before:SearchPage<T>, after:SearchPage<T>, key:(item:T)=>string):Patch<T>|undefined {
  const previous = new Map(before.items.map(item => [key(item),item]));
  const items = after.items.filter(item => {
    const old = previous.get(key(item));
    if (!old) return true;
    for (const field in item) if (item[field]!==old[field]) return true;
    for (const field in old) if (!(field in item)) return true;
    return false;
  });
  const moved = before.items.length !== after.items.length ||
    after.items.some((item,index) => key(before.items[index]!) !== key(item));
  if (!moved && !items.length && before.more === after.more) return;
  return {items, more:after.more, order:moved ? after.items.map(key) : undefined};
}

function apply<T>(page:SearchPage<T>, patch:Patch<T>|undefined, key:(item:T)=>string):SearchPage<T> {
  if (!patch) return page;
  const updates = new Map(patch.items.map(item => [key(item),item]));
  if (!patch.order) return {more:patch.more, items:page.items.map(item => updates.get(key(item)) ?? item)};
  for (const item of page.items) if (!updates.has(key(item))) updates.set(key(item),item);
  return {more:patch.more, items:patch.order.map(id => {
    const item = updates.get(id);
    if (!item) throw new Error("Invalid library page");
    return item;
  })};
}

const byID = (item:{id:string}) => item.id;
const byShot = (item:ImageHit) => item.shot;

export function libraryUpdate(before:LibraryResults|undefined, after:LibraryResults, base:number):LibraryUpdate|null {
  const version = base + 1;
  if (!before || !!before.images !== !!after.images || !!before.projects !== !!after.projects) {
    return {version, snapshot:after};
  }
  const meetings = diff(before, after, byID);
  const images = before.images && after.images && diff(before.images, after.images, byShot);
  const projects = before.projects && after.projects && diff(before.projects, after.projects, byID);
  return meetings || images || projects ? {version,base,meetings,images,projects} : null;
}

export function applyLibraryUpdate(before:LibraryResults|undefined, update:LibraryUpdate):LibraryResults {
  if ("snapshot" in update) return update.snapshot;
  if (!before) throw new Error("Missing library page");
  return {
    ...apply(before,update.meetings,byID),
    images:before.images && apply(before.images,update.images,byShot),
    projects:before.projects && apply(before.projects,update.projects,byID),
  };
}
