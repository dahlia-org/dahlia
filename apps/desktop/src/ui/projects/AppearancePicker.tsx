import { Check } from "lucide-react";
import { defaultProjectAppearance, projectColors, projectIcons, type ProjectAppearance, type ProjectColor } from "../../contract/project-appearance";
import { translate, type Message } from "../language";
import { symbols } from "./ProjectMark";

const colors = {
  neutral: "グレー", red: "赤", orange: "オレンジ", yellow: "黄", green: "緑", blue: "青", purple: "紫", pink: "ピンク",
} satisfies Record<ProjectColor, Message>;

export function AppearancePicker({value, change}: {value: ProjectAppearance; change: (value: ProjectAppearance) => void}) {
  const {icon, color} = value;
  return <div className="project-picker" data-color={color}>
    <div className="project-picker-label">
      {translate("アイコンと色")}
      <button className="quiet" type="button" disabled={icon === defaultProjectAppearance.icon && color === defaultProjectAppearance.color}
        onClick={() => change(defaultProjectAppearance)}>{translate("既定に戻す")}</button>
    </div>
    <div className="project-swatches" role="radiogroup" aria-label={translate("プロジェクトの色")}>
      {projectColors.map(choice => <label key={choice} data-color={choice} aria-description={translate(colors[choice])}>
        <input type="radio" name="color" aria-label={translate(colors[choice])} value={choice} checked={choice === color}
          onChange={() => change({icon, color: choice})}/>
        <span>{choice === color && <Check aria-hidden/>}</span>
      </label>)}
    </div>
    <div className="project-symbols" role="radiogroup" aria-label={translate("プロジェクトのアイコン")}>
      {projectIcons.map(choice => {
        const [Icon, label] = symbols[choice];
        return <label key={choice} aria-description={translate(label)}>
          <input type="radio" name="icon" aria-label={translate(label)} value={choice} checked={choice === icon}
            onChange={() => change({icon: choice, color})}/>
          <Icon aria-hidden/>
        </label>;
      })}
    </div>
  </div>;
}
