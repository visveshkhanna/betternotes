'use client';
import type { Nodes, Parents, Table } from 'mdast';
import { fromMarkdown } from 'mdast-util-from-markdown';
import { gfmFromMarkdown } from 'mdast-util-gfm';
import { gfm } from 'micromark-extension-gfm';
import { Fragment, type ReactNode, useDeferredValue, useMemo } from 'react';

interface Props {
  text: string;
  /** Called with a position on the task's line. */
  onToggle?: (offset: number) => void;
}

/** The finished page. Built as elements, so nothing typed here can run as HTML. */
export default function Preview({ text, onToggle }: Props) {
  const shown = useDeferredValue(text);
  const tree = useMemo(() => fromMarkdown(shown, { extensions: [gfm()], mdastExtensions: [gfmFromMarkdown()] }), [shown]);
  return <div className="md-page">{children(tree, onToggle)}</div>;
}

const children = (node: Parents, onToggle: Props['onToggle']): ReactNode =>
  // biome-ignore lint/suspicious/noArrayIndexKey: the tree is rebuilt on every change
  node.children.map((child, index) => <Fragment key={index}>{render(child, onToggle)}</Fragment>);

function render(node: Nodes, onToggle: Props['onToggle']): ReactNode {
  const inside = 'children' in node ? children(node, onToggle) : null;
  switch (node.type) {
    case 'text': return node.value;
    case 'html': return node.value;
    case 'paragraph': return <p>{inside}</p>;
    // The note's title is the page's heading, so these aren't headings of the website.
    case 'heading': return <div className={`md-h${Math.min(node.depth, 4)}`} role="heading" aria-level={Math.min(node.depth + 2, 6)}>{inside}</div>;
    case 'strong': return <strong>{inside}</strong>;
    case 'emphasis': return <em>{inside}</em>;
    case 'delete': return <del>{inside}</del>;
    case 'inlineCode': return <code>{node.value}</code>;
    case 'code': return <pre>{node.value}</pre>;
    case 'blockquote': return <blockquote>{inside}</blockquote>;
    case 'break': return <br />;
    case 'thematicBreak': return <hr />;
    case 'image': return node.alt;
    case 'link':
      return /^(https?:|mailto:)/i.test(node.url) ? <a href={node.url} target="_blank" rel="noopener noreferrer nofollow">{inside}</a> : inside;
    case 'list': return node.ordered ? <ol start={node.start ?? 1}>{inside}</ol> : <ul>{inside}</ul>;
    case 'listItem': {
      if (typeof node.checked !== 'boolean') return <li>{inside}</li>;
      const offset = node.position!.start.offset!;
      return (
        <li className={node.checked ? 'md-task md-finished' : 'md-task'}>
          <label>
            <input type="checkbox" checked={node.checked} disabled={!onToggle} onChange={() => onToggle?.(offset)} />
            <span>{children({ ...node, children: node.children.slice(0, 1) }, onToggle)}</span>
          </label>
          {children({ ...node, children: node.children.slice(1) }, onToggle)}
        </li>
      );
    }
    case 'table': return <PreviewTable table={node} onToggle={onToggle} />;
    default: return inside;
  }
}

function PreviewTable({ table, onToggle }: { table: Table; onToggle: Props['onToggle'] }) {
  const [head, ...rows] = table.children;
  const cells = (row: typeof head, Cell: 'th' | 'td') =>
    row.children.map((cell, index) => (
      // biome-ignore lint/suspicious/noArrayIndexKey: columns don't move
      <Cell key={index} style={{ textAlign: table.align?.[index] ?? undefined }}>
        {children(cell, onToggle)}
      </Cell>
    ));
  return (
    <div className="md-scroll">
      <table>
        <thead><tr>{cells(head, 'th')}</tr></thead>
        <tbody>
          {rows.map((row, index) => (
            // biome-ignore lint/suspicious/noArrayIndexKey: rows don't move
            <tr key={index}>{cells(row, 'td')}</tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
