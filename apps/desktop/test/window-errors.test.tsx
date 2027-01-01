import { expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import { setLanguage } from "../src/ui/language";
import { ErrorBanner, WindowErrors } from "../src/ui/WindowErrors";

test("pending-edit recording notices omit permission actions without hiding them for capture or meeting failures",()=>{
  const render=(meeting?:string,source:"start"|"capture"="start")=>renderToStaticMarkup(<WindowErrors
    local={{errors:[{meeting,source,message:"notice"}],report:()=>{},dismiss:()=>{}}}
    meeting={meeting} checkAccess={()=>{}} dismiss={()=>{}}/>);
  expect(render().match(/<button/g)).toHaveLength(1);
  expect(render("meeting").match(/<button/g)).toHaveLength(2);
  expect(render(undefined,"capture").match(/<button/g)).toHaveLength(2);
});

test("uncertain language warnings retain their count without claiming a specific winner",()=>{
  setLanguage("en");
  try {
    const render=(message:string)=>renderToStaticMarkup(<ErrorBanner message={message} close={()=>{}}/>);
    expect(render("12 区間の言語を判定できませんでした。文字起こしの結果をご確認ください。")).toContain("language errors (12 affected segments)");
    expect(render("ライブ認識の言語を利用できません。録音後に文字起こしをお試しください。")).toContain("The live transcription language is unavailable");
    expect(render("12 other errors")).toContain("12 other errors");
  } finally { setLanguage("ja"); }
});
