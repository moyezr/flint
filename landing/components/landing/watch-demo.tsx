"use client";

import { Play, X } from "lucide-react";
import { useRef, useState } from "react";
import DemoVideo from "./demo-video";

export function WatchDemo() {
  const modal = useRef<HTMLDialogElement>(null);
  const [playing, setPlaying] = useState(false);

  return (
    <>
      <button className="watch" onClick={() => {
        modal.current?.showModal();
        setPlaying(true);
      }}>
        <Play size={15} fill="currentColor" /> Watch demo
      </button>
      <dialog ref={modal} className="film" aria-label="Flint demo" onClose={() => setPlaying(false)}
        onClick={(event) => { if (event.target === event.currentTarget) modal.current?.close(); }}>
        <button aria-label="Close video" onClick={() => modal.current?.close()}><X /></button>
        {playing && <DemoVideo autoPlay />}
      </dialog>
    </>
  );
}
