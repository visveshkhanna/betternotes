/** A screenshot of the app in the reader's theme. */
export function Window({ name, alt, eager = false, className = '' }: { name: string; alt: string; eager?: boolean; className?: string }) {
  const size = name === 'quickopen' ? { width: 1160, height: 816 } : { width: 2360, height: 1480 };
  return (
    <span className={`window not-prose block ${className}`}>
      {(['light', 'dark'] as const).map((theme) => (
        // eslint-disable-next-line @next/next/no-img-element
        <img
          key={theme}
          src={`/screens/${name}-${theme}.webp`}
          alt={alt}
          {...size}
          loading={eager ? 'eager' : 'lazy'}
          className={`h-auto w-full ${theme === 'light' ? 'dark:hidden' : 'hidden dark:block'}`}
        />
      ))}
    </span>
  );
}
