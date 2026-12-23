import { expect, test } from "bun:test";
import { mainWindowFrame } from "../src/main/main-window-frame";

test("main window leaves room for the sidebar, page and chat without filling a large display",()=>{
  expect(mainWindowFrame({x:0,y:33,width:1728,height:1084})).toEqual({x:144,y:105,width:1440,height:940});
});

test.each([
  {x:80,y:25,width:1200,height:730},
  {x:-1024,y:32,width:1024,height:669},
  {x:0,y:22,width:1512,height:880},
  {x:0,y:25,width:3440,height:1310},
])("main window is centered within the visible desktop at $width × $height",area=>{
  const {x,y,width,height}=mainWindowFrame(area);
  expect(width).toBeLessThan(area.width);
  expect(height).toBeLessThan(area.height);
  expect(Math.abs(2*(x-area.x)+width-area.width)).toBeLessThanOrEqual(1);
  expect(Math.abs(2*(y-area.y)+height-area.height)).toBeLessThanOrEqual(1);
});

test("an unavailable display still opens a usable main window",()=>{
  expect(mainWindowFrame({x:0,y:0,width:0,height:0})).toMatchObject({width:1120,height:740});
});
