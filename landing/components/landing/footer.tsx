import { BrandMark } from "./brand-mark";

export function Footer() {
  return (
    <footer className="site-width site-footer">
      <a href="#top" aria-label="Back to top"><BrandMark /></a>
      <nav aria-label="Footer">
        <a href="/beta">Install</a>
        <a href="/support">Support</a>
        <a href="/privacy">Privacy</a>
        <a href="/terms">Terms</a>
        <a href="/third-party-notices">Notices</a>
      </nav>
    </footer>
  );
}
