import { HomeLayout } from 'fumadocs-ui/layouts/home';
import { baseOptions } from '@/lib/layout.shared';

// Only here: the docs sidebar already lists these pages.
const links = [
  { text: 'Docs', url: '/docs' },
  { text: 'Shortcuts', url: '/docs/reference/shortcuts' },
  { text: 'Changelog', url: '/docs/changelog' },
];

export default function Layout({ children }: LayoutProps<'/'>) {
  return <HomeLayout {...baseOptions()} links={links}>{children}</HomeLayout>;
}
