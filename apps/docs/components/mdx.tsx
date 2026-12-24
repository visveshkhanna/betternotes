import defaultMdxComponents from 'fumadocs-ui/mdx';
import type { MDXComponents } from 'mdx/types';
import { DownloadButton } from '@/components/download';
import { Keys } from '@/components/keys';
import { Window } from '@/components/window';

export function getMDXComponents(components?: MDXComponents) {
  return {
    ...defaultMdxComponents,
    DownloadButton,
    Keys,
    Window,
    ...components,
  } satisfies MDXComponents;
}

export const useMDXComponents = getMDXComponents;

declare global {
  type MDXProvidedComponents = ReturnType<typeof getMDXComponents>;
}
