import { IBM_Plex_Mono, Inter, Space_Grotesk } from "next/font/google";

export const spaceGrotesk = Space_Grotesk({
  preload: false,
  variable: "--font-space-grotesk",
  subsets: ["latin"],
  display: "swap",
});

export const inter = Inter({
  variable: "--font-inter",
  subsets: ["latin"],
  display: "swap",
});

export const ibmPlexMono = IBM_Plex_Mono({
  preload: false,
  variable: "--font-ibm-plex-mono",
  subsets: ["latin"],
  weight: ["400", "500", "600"],
  display: "swap",
});
