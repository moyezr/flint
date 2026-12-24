import { ArrowDown } from "lucide-react";
import { BrandMark } from "./brand-mark";
import { WatchDemo } from "./watch-demo";

function Voiceprint() {
  // Each curve repeats one full period so it can drift without a visible seam.
  return (
    <div className="voiceprint" aria-hidden="true">
      <svg viewBox="0 0 530 170" fill="none" stroke="currentColor" strokeWidth="3.2">
        <path d="M-240 85 q60 -112 120 0 t120 0 t120 0 t120 0 t120 0 t120 0 t120 0" />
        <path d="M-300 85 q60 -76 120 0 t120 0 t120 0 t120 0 t120 0 t120 0 t120 0" />
        <path d="M-270 85 q60 92 120 0 t120 0 t120 0 t120 0 t120 0 t120 0 t120 0" />
        <path d="M-350 85 q60 -48 120 0 t120 0 t120 0 t120 0 t120 0 t120 0 t120 0 t120 0" />
        <path d="M-258 85 q60 -98 120 0 t120 0 t120 0 t120 0 t120 0 t120 0 t120 0" />
        <path d="M-324 85 q60 64 120 0 t120 0 t120 0 t120 0 t120 0 t120 0 t120 0 t120 0" />
      </svg>
    </div>
  );
}

export function Hero() {
  return (
    <header className="summit" id="top">
      <nav className="site-width masthead" aria-label="Primary">
        <a href="#top" aria-label="Flint home"><BrandMark /></a>
        <div className="navigation">
          <a href="#how">How it works</a>
          <a href="#typing-test">Speed test</a>
          <a href="#faq">FAQ</a>
        </div>
        <a className="nav-download" href="#download">Download <ArrowDown size={15} /></a>
      </nav>
      <div className="site-width headline">
        <h1><em>Your voice,<br />in writing.</em></h1>
        <p>Hold a key, speak, and Flint types wherever your cursor is. Private, offline dictation for Mac.</p>
        <div className="hero-actions">
          <a href="#download" className="ink-button">
            <svg width="20" height="21" viewBox="0 0 24 26" fill="currentColor" aria-hidden="true">
              <path d="M12.3 6C12 3.3 14.6.4 17.6.2c.2 2.8-2.4 6-5.3 5.8ZM21.9 8.6c-4.2 2.8-3.7 8.1.9 10.1-.8 2.3-3.1 6.5-5.6 6.5-1.8 0-2.5-1.1-4.7-1.1-2.1 0-3.2 1.1-4.7 1.1C5 25.2 1 18.8 1 13.4c0-4.2 2.7-7.3 6.4-7.3 2 0 3.5 1.2 4.8 1.2 1.2 0 3.1-1.4 5.3-1.3 1.8.1 3.4.9 4.4 2.6Z" />
            </svg>
            Download for Mac
          </a>
          <WatchDemo />
        </div>
        <small>Free during beta &nbsp;·&nbsp; Apple silicon &nbsp;·&nbsp; macOS 14+</small>
      </div>
      <Voiceprint />
      <div className="ridges" aria-hidden="true" />
    </header>
  );
}
