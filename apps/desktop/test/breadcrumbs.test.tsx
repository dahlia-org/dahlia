import { expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import { Breadcrumbs } from "../src/ui/Breadcrumbs";
import { unassigned } from "../src/contract/library";
import { translate } from "../src/ui/language";

test("the toolbar follows the current project and meeting without fetching closed menus", () => {
  const state = {projects: [{id:"a", name:"Design", instructions:""}], libraryRevision:1};
  const api = {projectActivity: async () => { throw new Error("unexpected project query"); }, projectMeetings: async () => { throw new Error("unexpected meeting query"); }};
  const noop = () => {};
  const render = (projectId?: string, title?: string) => renderToStaticMarkup(
    <Breadcrumbs openWorkspace={noop} api={api} state={state} projectId={projectId} projects={noop} select={noop}
      meeting={title === undefined ? undefined : {id:"m", title}}/>
  ).replace(/<[^>]+>/g, "");
  const workspace = translate("ワークスペース");
  expect(render()).toBe(workspace);
  expect(render("a")).toBe(`${workspace}/Design`);
  expect(render("a", "Review")).toBe(`${workspace}/Design/Review`);
  expect(render(unassigned)).toBe(workspace);
  expect(render(undefined, "Review")).toBe(`${workspace}/Review`);
  expect(render(undefined, " ")).toBe(`${workspace}/${translate("新しいミーティング")}`);
});
