export interface Span {
  from: number;
  to: number;
  /** A class in components/demo/demo.css. */
  style: string;
}

export interface Line {
  /** Where the line starts in the text. */
  from: number;
  text: string;
  spans: Span[];
  style: string;
}

const ITEM = /^(\s*)([-*+]|\d{1,9}[.)])(\s+)(?:(\[[ xX]\])(\s+|$))?/;
const FENCE = /^\s*(`{3,}(?!.*`)|~{3,})/;
// Longer lines are left plain, so a pasted file can't slow the page down.
const LONGEST = 2000;

/** Styles Markdown the way the app's editor does: line by line, and leaving the symbols in place. */
export function styleLines(text: string): Line[] {
  let from = 0;
  let fence = '';
  return text.split('\n').map((line) => {
    const start = from;
    from += line.length + 1;
    const mark = FENCE.exec(line)?.[1];
    const closes = fence && mark?.startsWith(fence) && line.trim() === mark;
    if (fence || mark) {
      const isFence = closes || (!fence && mark);
      if (closes) fence = '';
      else if (!fence && mark) fence = mark;
      return { from: start, text: line, style: 'md-code-line', spans: isFence && line ? [{ from: 0, to: line.length, style: 'md-marker' }] : [] };
    }
    if (line.length > LONGEST) return { from: start, text: line, style: '', spans: [] };
    return { from: start, text: line, ...styleLine(line) };
  });
}

function styleLine(line: string): Pick<Line, 'spans' | 'style'> {
  const spans: Span[] = [];
  const add = (from: number, to: number, style: string) => to > from && spans.push({ from, to, style });
  let style = '';
  let start = 0;

  const quote = /^\s*(>\s*)+/.exec(line);
  const heading = /^\s*(#{1,6})(?= |$)/.exec(line);
  const item = ITEM.exec(line);
  if (/^\s*([-*_])(\s*\1){2,}\s*$/.test(line)) {
    add(0, line.length, 'md-marker');
    return { spans, style };
  }
  if (quote) {
    style = 'md-quote';
    start = quote[0].length;
    add(0, start, 'md-marker');
  } else if (heading) {
    style = `md-h${Math.min(heading[1].length, 4)}`;
    start = heading[0].length;
    add(0, start, 'md-marker');
  } else if (/^\s*\|/.test(line)) {
    style = 'md-table';
    for (const pipe of line.matchAll(/\|/g)) add(pipe.index, pipe.index + 1, 'md-marker');
  } else if (item) {
    const [all, indent, marker, space, box] = item;
    style = /\d/.test(marker) ? 'md-item md-number' : 'md-item';
    add(indent.length, indent.length + marker.length, 'md-list');
    if (box) {
      const at = indent.length + marker.length + space.length;
      const isDone = box !== '[ ]';
      add(at, at + 3, isDone ? 'md-box md-ticked' : 'md-box');
      if (isDone) add(all.length, line.length, 'md-done');
    }
    start = all.length;
  }
  styleInline(line.slice(start), start, add);
  return { spans, style };
}

const INLINE =
  /\\.|(`+)(?!`)(.*?[^`])\1(?!`)|\[([^[\]]+)\]\(([^)\s]*)\)|https?:\/\/[^\s<>")]*[^\s<>").,;:!?]|(\*{1,3}|_{1,3}|~~)(?![\s*_~])(.*?[^\s*_~])\5(?!\5)/g;

function styleInline(text: string, offset: number, add: (from: number, to: number, style: string) => void) {
  for (const match of text.matchAll(INLINE)) {
    const [all, ticks, , label, , marks, inside] = match;
    const from = offset + match.index;
    const to = from + all.length;
    if (ticks) {
      add(from, to, 'md-code');
      add(from, from + ticks.length, 'md-marker');
      add(to - ticks.length, to, 'md-marker');
    } else if (label !== undefined) {
      add(from, to, 'md-link');
      add(from, from + 1, 'md-marker');
      add(from + 1 + label.length, to, 'md-marker');
    } else if (marks) {
      // snake_case isn't emphasis.
      if (marks[0] === '_' && (/\w/.test(text[match.index - 1] ?? '') || /\w/.test(text[match.index + all.length] ?? ''))) continue;
      if (marks === '~~') add(from, to, 'md-strike');
      else {
        if (marks.length !== 1) add(from, to, 'md-strong');
        if (marks.length !== 2) add(from, to, 'md-em');
      }
      add(from, from + marks.length, 'md-marker');
      add(to - marks.length, to, 'md-marker');
      styleInline(inside, from + marks.length, add);
    } else if (all[0] === 'h') {
      add(from, to, 'md-link');
    }
  }
}

/** Splits a line wherever its styles change, for drawing it without an editor. */
export function pieces({ text, spans }: Pick<Line, 'text' | 'spans'>): { text: string; style: string }[] {
  const edges = [...new Set([0, text.length, ...spans.flatMap(({ from, to }) => [from, to])])].sort((a, b) => a - b);
  return edges.slice(1).map((to, index) => ({
    text: text.slice(edges[index], to),
    style: spans.filter((span) => span.from <= edges[index] && span.to >= to).map((span) => span.style).join(' '),
  }));
}

/** What Return does in a list: the next marker, `null` to end the list, or `undefined` outside one. */
export function nextItem(line: string): string | null | undefined {
  const item = ITEM.exec(line);
  if (!item) return undefined;
  const [all, indent, marker, space, box] = item;
  if (!line.slice(all.length).trim()) return null;
  const next = marker.replace(/\d+/, (number) => String(Number(number) + 1));
  return indent + next + space + (box ? '[ ] ' : '');
}

/** The position of the space or x inside the box of the task at `offset`, if that line is a task. */
export function boxAt(text: string, offset: number): number | undefined {
  const start = text.lastIndexOf('\n', offset - 1) + 1;
  const end = text.indexOf('\n', offset);
  const item = ITEM.exec(text.slice(start, end < 0 ? undefined : end));
  return item?.[4] ? start + item[1].length + item[2].length + item[3].length + 1 : undefined;
}

export function toggleTask(text: string, offset: number): string {
  const box = boxAt(text, offset);
  if (box === undefined) return text;
  return text.slice(0, box) + (text[box] === ' ' ? 'x' : ' ') + text.slice(box + 1);
}

export function countTasks(text: string): { done: number; total: number } {
  const boxes = styleLines(text).flatMap((line) => line.spans.filter((span) => span.style.startsWith('md-box')));
  return { done: boxes.filter((box) => box.style.includes('ticked')).length, total: boxes.length };
}

/** The text without its symbols, for the list of notes. */
export function plain(text: string): string {
  return styleLines(text)
    .filter((line) => !line.spans.some((span) => span.style === 'md-marker' && span.from === 0 && span.to === line.text.length))
    .map((line) =>
      pieces(line)
        .filter((piece) => !/md-(marker|list|box)/.test(piece.style))
        .map((piece) => piece.text)
        .join('')
        .trim(),
    )
    .filter(Boolean)
    .join(' ');
}
