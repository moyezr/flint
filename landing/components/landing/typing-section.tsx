import { TypingTest } from "@/components/typing-test";

export function TypingSection() {
  return (
    <section className="pace" id="typing-test-section" aria-labelledby="typing-title">
      <div className="site-width">
        <h2 id="typing-title">How fast do you <em>type?</em></h2>
        <p>Take 15 seconds to compare your typing speed with a speaking pace of 130 words per minute.</p>
        <TypingTest />
      </div>
    </section>
  );
}
