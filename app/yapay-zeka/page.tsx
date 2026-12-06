"use client";

import { AppShell } from "@/components/app-shell";
import { AiAgentPanel } from "@/components/ai/ai-agent-panel";

export default function AiPage() {
  return (
    <AppShell>
      <h1 className="text-xl font-extrabold tracking-tight sm:text-2xl">Yapay Zekâ</h1>
      <p className="mt-1 text-xs text-muted-2 sm:text-sm">
        Anahtar oluştur, izinleri seç ve yapay zekânın neleri yapabileceğini gör
      </p>
      <div className="mt-4">
        <AiAgentPanel />
      </div>
    </AppShell>
  );
}
