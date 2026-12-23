export type FileChange = {
  oldLine: number;
  newLine: number;
  removed: string[];
  added: string[];
};

const blockLimit = 32;
const lookAhead = 96;

function lines(text: string) {
  return text.match(/[^\r\n]+(?:\r\n?|\n)?|\r\n?|\n/g) ?? [];
}

function nextMatch(original: string[], next: string[], oldStart: number, newStart: number, oldEnd: number, newEnd: number) {
  const positions = new Map<string, number>();
  for (let index = oldStart; index < Math.min(oldEnd, oldStart + lookAhead); index++) {
    const line = original[index];
    if (!positions.has(line)) positions.set(line, index);
  }
  let oldIndex = oldEnd, newIndex = newEnd;
  for (let index = newStart; index < Math.min(newEnd, newStart + lookAhead); index++) {
    const match = positions.get(next[index]);
    if (match !== undefined && match + index < oldIndex + newIndex) {
      oldIndex = match;
      newIndex = index;
    }
  }
  return {oldIndex, newIndex};
}

export function fileChanges(before: string, after: string): FileChange[] {
  if (before === after) return [];
  const original = lines(before), next = lines(after);
  let oldEnd = original.length, newEnd = next.length;
  let oldStart = 0, newStart = 0;
  const changes: FileChange[] = [];
  while (oldEnd && newEnd && original[oldEnd - 1] === next[newEnd - 1]) {
    oldEnd--;
    newEnd--;
  }
  while (oldStart < oldEnd || newStart < newEnd) {
    if (oldStart < oldEnd && newStart < newEnd && original[oldStart] === next[newStart]) {
      oldStart++;
      newStart++;
      continue;
    }
    const {oldIndex, newIndex} = changes.length + 1 === blockLimit || oldStart === oldEnd || newStart === newEnd
      ? {oldIndex: oldEnd, newIndex: newEnd}
      : nextMatch(original, next, oldStart, newStart, oldEnd, newEnd);
    changes.push({
      oldLine: oldStart + 1, newLine: newStart + 1,
      removed: original.slice(oldStart, oldIndex), added: next.slice(newStart, newIndex),
    });
    oldStart = oldIndex;
    newStart = newIndex;
  }
  return changes;
}

export function visibleLines(content: string[]) {
  return content.map(line => {
    const text = line.replace(/[\r\n]+$/, "");
    let end = text.length;
    while (end && (text[end - 1] === " " || text[end - 1] === "\t")) end--;
    const body = text.slice(0, end) + text.slice(end).replaceAll(" ", "·").replaceAll("\t", "⇥");
    if (line.endsWith("\r\n")) return body + "␍↵";
    if (line.endsWith("\r")) return body + "␍";
    return body || "↵";
  }).join("\n");
}
