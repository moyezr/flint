import { Plus } from "lucide-react";

const questions = [
  ["Does Flint work offline?", "Yes. Download a speech model once, then you can dictate without an internet connection. Flint transcribes on your Mac. Your voice and transcripts stay on your device."],
  ["Where can I dictate?", "Click into an email, chat, document or code editor. Flint uses macOS Accessibility to insert text. If an app blocks insertion, Flint can copy the text for you to paste."],
  ["Can I use a different shortcut?", "Yes. Pick Right Option, Fn, Control + Space or Command + Shift + Space. Prefer hands-free dictation? Switch to toggle mode and press once to start and again to stop."],
  ["Can Flint learn the words I use?", "Use Teach Flint for names, acronyms and technical terms. You can also correct a recent dictation with Fix. Review or delete your saved vocabulary on your Mac."],
  ["Can I use my MacBook mic with headphones?", "Yes. Keep your headphones as the output and choose the MacBook microphone under System Settings → Sound → Input. This sets the input for other apps too. In the preview build, use Flint → Settings → Dictation → Microphone to change it for Flint alone."],
  ["How much does Flint cost?", "The public beta is free. We plan to offer Flint as a one-time purchase after the beta. You don’t need a payment card to try it."],
];

export function Questions() {
  return (
    <section id="faq" className="site-width spread questions">
      <div className="intro">
        <h2>Good to <em>know.</em></h2>
        <p>Something else on your mind? <a href="mailto:moyezrabbani.work@gmail.com?subject=Flint%20beta">Email Moyez</a>.</p>
      </div>
      <div>
        {questions.map(([question, answer]) => (
          <details key={question}>
            <summary>{question}<Plus size={20} aria-hidden="true" /></summary>
            <p>{answer}</p>
          </details>
        ))}
      </div>
    </section>
  );
}
