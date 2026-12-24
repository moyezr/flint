import { BetaDownloadForm } from "./beta-download-form";
import { TypingResultNote } from "./typing-result-note";

export function BetaDownload() {
  return (
    <section className="signup" id="download" aria-labelledby="download-title">
      <div className="site-width spread">
        <div className="intro">
          <h2 id="download-title">Try Flint<br /> <em>for free.</em></h2>
          <p>Verify your email to download the public beta for Apple silicon Macs running macOS 14 or later.</p>
          <p className="fine">Flint is an independent beta and isn’t notarized by Apple yet. You’ll need to approve it on first launch. <a href="/beta">Installation guide</a></p>
        </div>
        <div className="signup-form">
          <TypingResultNote />
          <BetaDownloadForm />
          <p className="fine">We use your email for beta access and essential release updates. <a href="/privacy">Privacy policy</a></p>
        </div>
      </div>
    </section>
  );
}
