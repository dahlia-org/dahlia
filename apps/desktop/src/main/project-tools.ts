import type { Project } from "../contract/library";
import type { Store } from "../storage/store";
import { content, string, term, text, tool, type Args } from "./tool-input";

const expected={expected_project_id:{type:["string","null"]},expected_project_ids:{type:"array",items:text,uniqueItems:true}};
export const projectReads=[
  tool("list_workspaces","List the personal workspace on this Mac.",{}),
  tool("query_projects","Find flat projects by name or ID. Counts exclude trash.",{query:text,project_id:text},[]),
  tool("get_project","Read a project, meeting count and revision. AI instructions require project editing access.",{project_id:text}),
];
export const projectWrites=[
  tool("create_project","Create a flat project. Description is an instruction used by AI. Set it only on explicit request.",
    {workspace_id:text,name:text,description:text},["workspace_id","name"]),
  tool("update_project","Edit the name or AI instructions (description) against the revision returned by get_project.",
    {project_id:text,revision:text,name:text,description:text},["project_id","revision"]),
  tool("set_meeting_project_assignment","Add a project, preserving others, after checking expected_project_ids from get_meetings. A singular expected_project_id replaces a sole membership (null if none).",
    {meeting_id:text,project_id:text,...expected},["meeting_id","project_id"]),
  tool("remove_meeting_project_assignment","Remove project_id only after checking expected_project_ids, or remove the sole expected_project_id.",
    {meeting_id:text,project_id:text,...expected},["meeting_id"]),
];

export function projectRevision(project:Project) {
  return Bun.SHA256.hash(JSON.stringify([project.id,project.name,project.instructions]),"hex");
}

type ProjectStore = Pick<Store,"workspace"|"library"|"requireMeeting">;

export function planAssignment(store:Pick<ProjectStore,"library"|"requireMeeting">,remove:boolean,args:Args) {
  const id=string(args.meeting_id);
  store.requireMeeting(id);
  const metadata=store.library.metadata(id);
  const multiple=args.expected_project_ids!==undefined;
  if (metadata.trashed || multiple===(args.expected_project_id!==undefined)) throw new Error("Check membership");
  const expectedProjects=multiple ? args.expected_project_ids : args.expected_project_id===null ? [] : [string(args.expected_project_id)];
  if (!Array.isArray(expectedProjects) || expectedProjects.some(value=>typeof value!=="string") ||
      expectedProjects.length!==metadata.projects.length || metadata.projects.some(project=>!expectedProjects.includes(project))) throw new Error("Invalid membership");
  const target=remove && !multiple ? string(args.expected_project_id) : string(args.project_id);
  if (remove && (args.project_id!==undefined && args.project_id!==target || !expectedProjects.includes(target))) throw new Error("Invalid target");
  const projects=remove ? expectedProjects.filter(project=>project!==target) : multiple ? [...new Set([...expectedProjects,target])] : [target];
  const modified=projects.length!==metadata.projects.length || projects.some(project=>!metadata.projects.includes(project));
  return {id,projects,expectedProjects:metadata.projects,modified};
}

export function planProject(store:Pick<ProjectStore,"library">,name:string,args:Args) {
  if (name!=="create_project" && name!=="update_project") throw new Error("Invalid project operation");
  const expected=name==="update_project" ? store.library.projects().find(project=>project.id===args.project_id) : undefined;
  if (name==="update_project" && (!expected || projectRevision(expected)!==args.revision || args.name===undefined && args.description===undefined)) {
    throw new Error("Check project revision");
  }
  const title=args.name===undefined && expected ? expected.name : string(args.name).trim();
  const instructions=args.description===undefined ? expected?.instructions ?? "" : string(args.description);
  if (!title || title.length>120) throw new Error("Invalid project name");
  return {expected,title,instructions};
}

export function projectTool(store:ProjectStore,changed:(id:string,kind:"projects"|"meeting")=>void,name:string,args:Args,canEdit:boolean) {
  const {workspace,library}=store;
  if (name==="list_workspaces") return content({workspaces:[{workspace_id:workspace,name:"Personal",account_type:"local",account_id:"local",access_state:"available"}]});
  if (name==="query_projects" || name==="get_project") {
    const query=term(args.query)?.toLowerCase(), id=term(args.project_id);
    const counts=new Map(library.projectActivity().map(row=>[row.id,row.count]));
    const projects=library.projects().filter(project=>(!id || id===project.id) && (!query || project.name.toLowerCase().includes(query)))
      .map(project=>({id:project.id,project_id:project.id,name:project.name,direct_meeting_count:counts.get(project.id) ?? 0,
        ...(canEdit && {revision:projectRevision(project),description:project.instructions})}));
    if (name==="get_project" && !projects.length) throw new Error("Unknown project");
    return content({workspace_id:workspace,projects});
  }
  if (!canEdit) throw new Error("Project editing disabled");
  if (name.endsWith("_meeting_project_assignment")) {
    const {id,projects,expectedProjects,modified}=planAssignment(store,name.startsWith("remove_"),args);
    library.organize({id,projects,expectedProjects});
    if (modified) changed(id,"meeting");
    return content({changed:modified,changed_meeting_ids:modified ? [id] : [],project_ids:projects});
  }
  const {expected,title,instructions}=planProject(store,name,args);
  const modified=expected?.name!==title || expected.instructions!==instructions;
  const id=modified ? library.project({id:expected?.id,name:title,instructions,expected}) : expected.id;
  if (modified) changed(id,"projects");
  return content({changed:modified,project:{project_id:id,name:title,description:instructions,revision:projectRevision({id,name:title,instructions})}});
}
