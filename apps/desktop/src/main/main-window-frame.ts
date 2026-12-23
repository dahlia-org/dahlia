type Frame={x:number;y:number;width:number;height:number};

export function mainWindowFrame(area:Frame):Frame {
  if (area.width<=0 || area.height<=0) return {x:40,y:48,width:1120,height:740};
  const width=Math.min(1440,Math.round(area.width*.92));
  const height=Math.min(940,Math.round(area.height*.94));
  return {
    x:area.x+Math.round((area.width-width)/2),
    y:area.y+Math.round((area.height-height)/2),
    width,height,
  };
}
