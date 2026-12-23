import { expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import { WindowErrors } from "../src/ui/WindowErrors";

test("pending-edit recording notices omit permission actions without hiding them for capture or meeting failures",()=>{
  const render=(meeting?:string,source:"start"|"capture"="start")=>renderToStaticMarkup(<WindowErrors
    local={{errors:[{meeting,source,message:"notice"}],report:()=>{},dismiss:()=>{}}}
    meeting={meeting} checkAccess={()=>{}} dismiss={()=>{}}/>);
  expect(render().match(/<button/g)).toHaveLength(1);
  expect(render("meeting").match(/<button/g)).toHaveLength(2);
  expect(render(undefined,"capture").match(/<button/g)).toHaveLength(2);
});
