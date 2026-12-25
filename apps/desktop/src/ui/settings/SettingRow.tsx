import { cloneElement, isValidElement, useId, type ReactNode } from "react";

type SectionProps = {title?:ReactNode; description?:ReactNode; setting?:string; children:ReactNode};

export function SettingsSection({title, description, setting, children}: SectionProps) {
  const heading = useId();
  return <div className="settings-section" role={title ? "group" : undefined} aria-labelledby={title ? heading : undefined} data-setting={setting}>
    {title && <h3 id={heading}>{title}</h3>}
    {description && <p>{description}</p>}
    <div className="settings-card">{children}</div>
  </div>;
}

type RowProps = {title:ReactNode; description?:ReactNode; setting?:string; stacked?:boolean; children:ReactNode};

export function SettingRow({title, description, setting, stacked, children}: RowProps) {
  const note = useId();
  const control = description && isValidElement<{"aria-describedby"?:string}>(children)
    ? cloneElement(children, {"aria-describedby":note}) : children;
  return <div className="setting-row" data-setting={setting} data-stacked={stacked || undefined}>
    <label><span className="setting-title">{title}</span>{control}</label>
    {description && <small id={note}>{description}</small>}
  </div>;
}
