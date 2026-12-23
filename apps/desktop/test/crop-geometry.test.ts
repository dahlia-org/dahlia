import {expect,test} from "bun:test";
import {adjustFrame,cropRegion,drawFrame,pixelFrame,validFrame} from "../src/ui/images/crop-geometry";

const size={width:100,height:200};
const frame={left:29,top:70,right:55,bottom:159};

test("pixel coordinates round-trip without including neighboring pixels; entire image removes the crop",()=>{
  expect(pixelFrame(cropRegion(frame,size),size)).toEqual(frame);
  expect(pixelFrame({left:.291,top:.351,right:.551,bottom:.791},size)).toEqual({...frame,right:56});
  expect(cropRegion(pixelFrame(null,size),size)).toBeNull();
  expect(validFrame({...frame,left:54},size)).toBeFalse();
  expect(validFrame({...frame,bottom:201},size)).toBeFalse();
});

test("drawing in reverse, moving against edges and repeated pointer deltas preserve the intended area",()=>{
  expect(drawFrame({x:55,y:159},{x:29,y:70},size)).toEqual(frame);
  expect(drawFrame({x:100,y:200},{x:110,y:200},size)).toEqual({left:98,top:198,right:100,bottom:200});
  expect(adjustFrame(frame,"move",{x:-300,y:90},size)).toEqual({left:0,top:111,right:26,bottom:200});
  expect(adjustFrame(frame,"move",{x:80,y:-300},size)).toEqual({left:74,top:0,right:100,bottom:89});
});

test("each corner keeps the opposite one fixed, including at the two-pixel minimum",()=>{
  expect(adjustFrame(frame,"top-left",{x:100,y:100},size)).toEqual({...frame,left:53,top:157});
  expect(adjustFrame(frame,"bottom-left",{x:1,y:10},size)).toEqual({...frame,left:30,bottom:169});
  expect(adjustFrame(frame,"top-right",{x:90,y:-10},size)).toEqual({...frame,right:100,top:60});
  expect(adjustFrame(frame,"bottom-right",{x:-90,y:-100},size)).toEqual({...frame,right:31,bottom:72});
});
