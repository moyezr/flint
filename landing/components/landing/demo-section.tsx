"use client";

import { useState } from "react";
import { Mail, MessageSquare, Terminal } from "lucide-react";

const examples = [
  {
    name: "Mail", icon: Mail, title: "New message",
    spoken: "Hi Sam, um, can we move the review to Friday? I’ll have the new sketches ready by then.",
    written: "Hi Sam, can we move the review to Friday? I’ll have the new sketches ready by then.",
  },
  {
    name: "Messages", icon: MessageSquare, title: "Message to Jules",
    spoken: "Meet me at the, uh, south entrance. I’ve got the tickets.",
    written: "Meet me at the south entrance. I’ve got the tickets.",
  },
  {
    name: "Code", icon: Terminal, title: "Developer prompt",
    spoken: "Check the type script errors before you push the new branch to git hub.",
    written: "Check the TypeScript errors before you push the new branch to GitHub.",
  },
];

export function DemoSection() {
  const [index, setIndex] = useState(0);
  const example = examples[index];
  return (
    <section id="how" className="site-width spread how">
      <div className="intro">
        <h2>From speech<br />to <em>sentence.</em></h2>
        <p>Put your cursor in a text field. Hold <kbd>Right Option</kbd> and speak. Release to insert your words, with filler words removed and punctuation in place.</p>
        <div className="examples" role="group" aria-label="Dictation examples">
          {examples.map(({ name, icon: Icon }, i) => (
            <button key={name} aria-pressed={index === i} onClick={() => setIndex(i)}>
              <Icon size={16} />{name}
            </button>
          ))}
        </div>
      </div>
      <div className="example-art" aria-live="polite">
        <div className="spoken">
          <span className="sound" aria-hidden="true"><i /><i /><i /><i /><i /><i /><i /></span>
          <p>“{example.spoken}”</p>
        </div>
        <div className="draft">
          <div><i aria-hidden="true" />{example.title}</div>
          <p key={index}>{example.written}</p>
        </div>
      </div>
    </section>
  );
}
