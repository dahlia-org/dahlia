import { useLayoutEffect, useRef, useState, type RefObject } from "react";
import { AudioLines, Captions, ImageIcon, Layers, Scan, Sparkles, TextAlignStart, Video } from "lucide-react";
import { language, translate } from "../language";
import { settingPages } from "../../contract/setting-navigation";
import { connector, processingEdges, processingSources, processingStages, workspaceStep, workspaceSteps, type ProcessingPage } from "./meeting-processing";
import "./meeting-processing.css";

const icons = {
  audio:AudioLines, video:Video, subtitles:Captions, recording:TextAlignStart, screenshots:Scan,
  workspace:Layers, generation:Sparkles, vision:ImageIcon,
};

type Props = {active:ProcessingPage; select:(page:ProcessingPage)=>void; focus:RefObject<boolean>};

export function MeetingProcessingFlow({active, select, focus}: Props) {
  const grid = useRef<HTMLDivElement>(null);
  const [paths, setPaths] = useState<string[]>([]);
  const hint = translate("図の項目をクリックすると、下に設定が表示されます。");
  const current = language();

  useLayoutEffect(()=>{
    const element = grid.current;
    if (!element) return;
    const selected = element.querySelector<HTMLElement>('[aria-pressed="true"]');
    const flow = element.parentElement;
    if (selected && flow) {
      if (focus.current) selected.focus({preventScroll:true});
      const bounds = flow.getBoundingClientRect();
      const button = selected.getBoundingClientRect();
      if (button.right > bounds.right) flow.scrollLeft += button.right - bounds.right;
    }
    focus.current = false;
    function measure() {
      const origin = element!.getBoundingClientRect();
      const box = (id:string) => {
        const rect = element!.querySelector(`[data-node="${id}"]`)?.getBoundingClientRect();
        return rect && {left:rect.left-origin.left, top:rect.top-origin.top, right:rect.right-origin.left, bottom:rect.bottom-origin.top};
      };
      setPaths(processingEdges.flatMap(([from,to])=>{
        const start = box(from), end = box(to);
        return start && end ? [connector(start,end)] : [];
      }));
    }
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(element);
    for (const node of element.querySelectorAll("[data-node]")) observer.observe(node);
    return ()=>observer.disconnect();
  },[]);

  function node(page:ProcessingPage, label:string, timing?:string) {
    const Icon = icons[page];
    return <button type="button" key={page} data-node={page} data-page={page} aria-pressed={active===page} aria-description={hint}
      className={timing ? "processing-stage" : "processing-step"} onClick={()=>select(page)}>
      <Icon aria-hidden/><span>{label}</span>{timing && <small>{timing}</small>}
    </button>;
  }

  return <div className="processing-hub">
    <header>
      <h2>{settingPages.recording[current]}</h2>
      <p>{translate("音声と映像のデータ処理を設定します。")}</p>
    </header>
    <h3 id="processing-flow-title">{translate("ミーティングのデータ処理")}</h3>
    <div className="processing-flow">
      <div className="processing-grid" ref={grid} role="group" aria-labelledby="processing-flow-title">
        {processingSources.map(({id,label})=>{
          const Icon = icons[id];
          return <span key={id} className="processing-source" data-node={id} data-source={id}><Icon aria-hidden/>{label[current]}</span>;
        })}
        {processingStages.map(stage=>node(stage.page,stage.label[current],stage.timing[current]))}
        <button type="button" className="processing-workspace" data-page={workspaceStep.page} aria-pressed={active===workspaceStep.page}
          aria-description={hint} onClick={()=>select(workspaceStep.page)}>
          <Layers aria-hidden/><span>{workspaceStep.label[current]}</span>
        </button>
        <span className="processing-workspace-spacer" aria-hidden><Layers/>{workspaceStep.label[current]}</span>
        {workspaceSteps.map(step=>node(step.page,step.label[current]))}
        <svg className="processing-arrows" aria-hidden><path d={paths.join("")}/></svg>
      </div>
    </div>
    <p className="processing-hint">{hint}</p>
  </div>;
}
