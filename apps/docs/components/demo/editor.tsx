'use client';
import { defaultKeymap, history, historyKeymap } from '@codemirror/commands';
import { EditorState, RangeSetBuilder, type StateCommand, StateField, type Text } from '@codemirror/state';
import { Decoration, type DecorationSet, EditorView, keymap } from '@codemirror/view';
import { useEffect, useEffectEvent, useRef } from 'react';
import { boxAt, nextItem, styleLines } from '@/lib/demo/markdown';

function decorate(doc: Text): DecorationSet {
  const builder = new RangeSetBuilder<Decoration>();
  for (const line of styleLines(doc.toString())) {
    if (line.style) builder.add(line.from, line.from, Decoration.line({ class: line.style }));
    for (const span of line.spans.toSorted((a, b) => a.from - b.from || b.to - a.to)) {
      builder.add(line.from + span.from, line.from + span.to, Decoration.mark({ class: span.style }));
    }
  }
  return builder.finish();
}

const styling = StateField.define<DecorationSet>({
  create: (state) => decorate(state.doc),
  update: (value, change) => (change.docChanged ? decorate(change.state.doc) : value),
  provide: (field) => EditorView.decorations.from(field),
});

const continueList: StateCommand = ({ state, dispatch }) => {
  const { from, empty } = state.selection.main;
  const line = state.doc.lineAt(from);
  const next = nextItem(line.text);
  // At the very start of an item, Return makes room above it.
  if (!empty || next === undefined || from - line.from < line.text.trimEnd().length - line.text.trimStart().length + 2) return false;
  const change = next === null ? { from: line.from, to: line.to } : { from, insert: `\n${next}` };
  dispatch(state.update({ changes: change, selection: { anchor: next === null ? line.from : from + 1 + next.length }, userEvent: 'input', scrollIntoView: true }));
  return true;
};

const wrap = (before: string, after = before): StateCommand => ({ state, dispatch }) => {
  const { from, to } = state.selection.main;
  const isWrapped = state.sliceDoc(from - before.length, from) === before && state.sliceDoc(to, to + after.length) === after;
  dispatch(
    isWrapped
      ? state.update({
          changes: [{ from: from - before.length, to: from }, { from: to, to: to + after.length }],
          selection: { anchor: from - before.length, head: to - before.length },
        })
      : state.update({
          changes: [{ from, insert: before }, { from: to, insert: after }],
          selection: { anchor: from + before.length, head: to + before.length },
        }),
  );
  return true;
};

interface Props {
  value: string;
  onChange: (value: string) => void;
  isReadOnly: boolean;
}

/** The note's text. Give it a `key`, because each note has its own undo history. */
export function Editor({ value, onChange, isReadOnly }: Props) {
  const host = useRef<HTMLDivElement>(null);
  const view = useRef<EditorView>(null);
  const changed = useEffectEvent(onChange);

  // Made once. The effect below handles later values.
  const start = useEffectEvent(
    (parent: HTMLElement) =>
      new EditorView({
        parent,
        state: EditorState.create({
          doc: value,
          extensions: [
            history(),
            styling,
            EditorView.lineWrapping,
            EditorState.readOnly.of(isReadOnly),
            EditorView.editable.of(!isReadOnly),
            EditorView.contentAttributes.of({ 'aria-label': 'Note text', spellcheck: 'false', autocapitalize: 'sentences' }),
            keymap.of([
              { key: 'Enter', run: continueList },
              { key: 'Mod-b', run: wrap('**') },
              { key: 'Mod-i', run: wrap('*') },
              { key: 'Mod-e', run: wrap('`') },
              { key: 'Mod-Shift-x', run: wrap('~~') },
              { key: 'Mod-k', run: wrap('[', '](https://)') },
              ...historyKeymap,
              ...defaultKeymap,
            ]),
            EditorView.domEventHandlers({
              mousedown(event, view) {
                if (isReadOnly || !(event.target as HTMLElement).closest('.md-box')) return false;
                const box = boxAt(view.state.doc.toString(), view.posAtDOM(event.target as HTMLElement));
                if (box === undefined) return false;
                event.preventDefault();
                const insert = view.state.sliceDoc(box, box + 1) === ' ' ? 'x' : ' ';
                view.dispatch({ changes: { from: box, to: box + 1, insert } });
                return true;
              },
            }),
            EditorView.updateListener.of((update) => {
              if (update.docChanged) changed(update.state.doc.toString());
            }),
          ],
        }),
      }),
  );

  useEffect(() => {
    const editor = start(host.current!);
    view.current = editor;
    return () => editor.destroy();
  }, []);

  // A task ticked in the preview changes the text from outside.
  useEffect(() => {
    const editor = view.current;
    const old = editor?.state.doc.toString();
    if (!editor || old === undefined || old === value) return;
    let from = 0;
    while (from < old.length && old[from] === value[from]) from++;
    let end = 0;
    while (end < Math.min(old.length, value.length) - from && old.at(-1 - end) === value.at(-1 - end)) end++;
    editor.dispatch({ changes: { from, to: old.length - end, insert: value.slice(from, value.length - end) } });
  }, [value]);

  return <div ref={host} />;
}
