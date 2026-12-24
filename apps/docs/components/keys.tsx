/** Keys as keycaps, one for each symbol: "⇧⌘P" is three. */
export function Keys({ keys }: { keys: string }) {
  const caps = keys.match(/[⌘⇧⌥⌃]|[^⌘⇧⌥⌃]+/gu) ?? [keys];
  return (
    <span className="inline-flex items-center gap-1 align-middle">
      {caps.map((cap) => (
        <kbd key={cap} className="keycap">
          {cap}
        </kbd>
      ))}
    </span>
  );
}
