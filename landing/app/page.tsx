import { DemoSection } from "@/components/landing/demo-section";
import { Questions } from "@/components/landing/questions";
import { Hero } from "@/components/landing/hero";
import { BetaDownload } from "@/components/landing/pricing";
import { TypingSection } from "@/components/landing/typing-section";
import { TypingEconomicsProvider } from "@/components/landing/typing-economics-provider";
import { Footer } from "@/components/landing/footer";
import "./home.css";

export default function Home() {
  return (
    <div className="home">
      <Hero />
      <TypingEconomicsProvider>
        <main>
          <DemoSection />
          <TypingSection />
          <Questions />
          <BetaDownload />
        </main>
      </TypingEconomicsProvider>
      <Footer />
    </div>
  );
}
