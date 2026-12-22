import '@fontsource-variable/noto-sans-telugu';
import './styles.css';
import './compact.css';
import './register.css';
export const metadata = {
  title: 'Bunkwise • Fuel station',
  description: 'Sales, credit accounts and station operations',
  manifest: '/manifest.webmanifest',
  icons: { icon: '/icon.svg', apple: '/apple.png' },
};
export const viewport = {
  themeColor: [
    { media: '(prefers-color-scheme: light)', color: '#f3f6fc' },
    { media: '(prefers-color-scheme: dark)', color: '#0b101a' },
  ],
  width: 'device-width',
  initialScale: 1,
};
export default function Root({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
