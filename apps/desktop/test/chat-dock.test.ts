import { expect, test } from "bun:test";
import { clampDockWidth, dockKind, dockLayout } from "../src/ui/dock/layout";
import { agentOverlay } from "../src/ui/dock/useWorkspaceDock";

test("an open narrow Bot dock obscures navigation only while its Bot is available",()=>{
  const dock={kind:"agent",available:660,open:true,overlay:true,toggle:()=>{}} as const;
  expect(agentOverlay(dock,false)).toBeUndefined();
  expect(agentOverlay(dock,true)).toBe(dock);
  expect(agentOverlay({...dock,open:false},true)).toBeUndefined();
  expect(agentOverlay({...dock,overlay:false},true)).toBeUndefined();
});

test("personal and agent panels are mutually exclusive and never duplicate the main chat",()=>{
  expect(dockKind({page:"home"},"text")).toBe("chat");
  expect(dockKind({page:"projects"},"chat")).toBe("chat");
  expect(dockKind({page:"meeting"},"text")).toBe("chat");
  expect(dockKind({page:"meeting"},"chat")).toBeUndefined();
  expect(dockKind({page:"ai"},"text")).toBeUndefined();
  expect(dockKind({page:"ai",agent:"one"},"chat")).toBe("agent");
  expect(dockKind({page:"ai",agent:"one",section:"chat",thread:"work"},"text")).toBe("agent");
  expect(dockKind({page:"ai",agent:"one",section:"views"},"text")).toBe("agent");
  expect(dockKind({page:"ai",agent:"one",section:"view",path:"index.html"},"text")).toBe("agent");
  for (const section of ["inbox","events","schedules"] as const) {
    expect(dockKind({page:"ai",agent:"one",section},"text")).toBeUndefined();
  }
});

test("the chat panel reserves a readable page and restores its preferred width when space returns",()=>{
  expect(dockLayout(720,380)).toEqual({overlay:false,width:320,maximum:320});
  expect(dockLayout(750.7,380)).toEqual({overlay:false,width:350,maximum:350});
  expect(dockLayout(1050,380)).toEqual({overlay:false,width:380,maximum:520});
  expect(dockLayout(1150,680).width).toBe(520);
  expect(dockLayout(820,120).width).toBe(320);
});

test("the panel floats within narrow windows without forcing the main page offscreen",()=>{
  expect(dockLayout(719,380)).toEqual({overlay:true,width:380,maximum:520});
  expect(dockLayout(295,410).width).toBe(295);
  expect(dockLayout(0,380).width).toBe(0);
  expect(clampDockWidth(NaN)).toBe(380);
  expect(clampDockWidth(344.7)).toBe(345);
});
