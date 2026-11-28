"use client";

import { useCallback, useEffect, useState } from "react";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { RichContent } from "@/components/rich-text/rich-editor";
import { censorProfanity } from "@/lib/profanity";

export type BotCardMessage = {
  id: string;
  kind?: string | null;
  body: string;
  meta?: Record<string, unknown> | null;
};

type SurveyState = {
  id: string;
  title: string;
  options: string[];
  ends_at: string;
  counts: number[];
  total: number;
  my_vote: number | null;
  open: boolean;
};

type QuestionState = {
  id: string;
  title: string;
  body: string;
  ends_at: string;
  open: boolean;
  my_answer: string | null;
  total: number;
};

type GiftState = {
  id: string;
  title: string;
  body: string;
  reward: Record<string, unknown> | null;
  winners: number;
  remaining: number;
  claimed: boolean;
  won: boolean;
};

const FRAME_LABELS: Record<string, string> = {
  verified_seller: "Onaylı Satıcı çerçevesi",
  vip: "VIP çerçevesi",
  premium: "Premium çerçevesi",
  moderator: "Moderatör çerçevesi",
};

function str(value: unknown, fallback = ""): string {
  return typeof value === "string" ? value : fallback;
}

function num(value: unknown, fallback = 0): number {
  return typeof value === "number" && Number.isFinite(value) ? value : fallback;
}

function strArray(value: unknown): string[] {
  return Array.isArray(value) ? value.filter((item): item is string => typeof item === "string") : [];
}

function remainingLabel(endsAt: string, now: number): string {
  const diff = new Date(endsAt).getTime() - now;
  if (!Number.isFinite(diff) || diff <= 0) return "Süre doldu";
  const mins = Math.floor(diff / 60000);
  if (mins < 60) return `${mins} dk kaldı`;
  const hours = Math.floor(mins / 60);
  if (hours < 48) return `${hours} sa kaldı`;
  return `${Math.floor(hours / 24)} gün kaldı`;
}

function rewardChips(reward: Record<string, unknown> | null): string[] {
  if (!reward) return [];
  const chips: string[] = [];
  if (reward.vip) chips.push("VIP");
  if (reward.premium) chips.push("Premium");
  if (reward.moderator) chips.push("Moderatör");
  for (const frame of strArray(reward.frames)) chips.push(FRAME_LABELS[frame] ?? frame);
  return chips;
}

function BotLinkButton({ value }: { value: unknown }) {
  if (!value || typeof value !== "object") return null;
  const raw = value as { label?: unknown; url?: unknown; color?: unknown };
  const label = typeof raw.label === "string" ? raw.label.trim() : "";
  const url = typeof raw.url === "string" ? raw.url.trim() : "";
  if (!label || !url) return null;
  if (!/^(https?:\/\/|\/)/i.test(url)) return null;
  const color =
    typeof raw.color === "string" && /^#[0-9a-f]{6}$/i.test(raw.color) ? raw.color : "#f97316";
  const external = !url.startsWith("/");

  return (
    <a
      href={url}
      target={external ? "_blank" : undefined}
      rel={external ? "noopener noreferrer" : undefined}
      style={{ backgroundColor: color }}
      className="mt-2 block w-full rounded-lg px-3 py-2.5 text-center text-[0.8rem] font-extrabold text-white shadow-sm transition active:scale-[0.99]"
    >
      {label}
    </a>
  );
}

export function BotMessageCard({ message }: { message: BotCardMessage }) {
  const client = getSupabaseBrowserClient();
  const meta = (message.meta ?? {}) as Record<string, unknown>;
  const kind = message.kind ?? "text";

  const [survey, setSurvey] = useState<SurveyState | null>(null);
  const [gift, setGift] = useState<GiftState | null>(null);
  const [question, setQuestion] = useState<QuestionState | null>(null);
  const [answerDraft, setAnswerDraft] = useState("");
  const [answerSaved, setAnswerSaved] = useState(false);
  const [claimResult, setClaimResult] = useState<"won" | "lost" | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [now, setNow] = useState<number | null>(null);

  const surveyId = str(meta.survey_id);
  const giftId = str(meta.gift_id);
  const questionId = str(meta.question_id);

  useEffect(() => {
    setNow(Date.now());
    const timer = window.setInterval(() => setNow(Date.now()), 30_000);
    return () => window.clearInterval(timer);
  }, []);

  const loadSurvey = useCallback(async () => {
    if (!surveyId || !client) return;
    const { data } = await client.rpc("bot_survey_state", { p_survey: surveyId });
    if (data) setSurvey(data as SurveyState);
  }, [client, surveyId]);

  const loadGift = useCallback(async () => {
    if (!giftId || !client) return;
    const { data } = await client.rpc("bot_gift_state", { p_gift: giftId });
    if (data) {
      const state = data as GiftState;
      setGift(state);
      if (state.claimed) setClaimResult(state.won ? "won" : "lost");
    }
  }, [client, giftId]);

  const loadQuestion = useCallback(async () => {
    if (!questionId || !client) return;
    const { data } = await client.rpc("bot_question_state", { p_question: questionId });
    if (data) {
      const state = data as QuestionState;
      setQuestion(state);
      if (state.my_answer) setAnswerDraft((prev) => (prev ? prev : state.my_answer ?? ""));
    }
  }, [client, questionId]);

  useEffect(() => {
    if (kind === "survey") void loadSurvey();
    if (kind === "gift") void loadGift();
    if (kind === "question") void loadQuestion();
  }, [kind, loadGift, loadQuestion, loadSurvey]);

  async function vote(option: number) {
    if (!surveyId || busy || !client) return;
    setBusy(true);
    setError(null);
    const { data, error: rpcError } = await client.rpc("bot_survey_vote", {
      p_survey: surveyId,
      p_option: option,
    });
    setBusy(false);
    if (rpcError) {
      setError(rpcError.message);
      void loadSurvey();
      return;
    }
    setSurvey(data as SurveyState);
  }

  async function sendAnswer() {
    if (!questionId || busy || !client) return;
    const text = answerDraft.trim();
    if (!text) {
      setError("Cevabını yazmadan gönderemezsin.");
      return;
    }
    setBusy(true);
    setError(null);
    const { data, error: rpcError } = await client.rpc("bot_question_answer", {
      p_question: questionId,
      p_answer: censorProfanity(text),
    });
    setBusy(false);
    if (rpcError) {
      setError(rpcError.message);
      void loadQuestion();
      return;
    }
    const saved = (data ?? {}) as { my_answer?: string };
    if (saved.my_answer) {
      setAnswerDraft(saved.my_answer);
      setQuestion((prev) => (prev ? { ...prev, my_answer: saved.my_answer ?? null } : prev));
    }
    setAnswerSaved(true);
    void loadQuestion();
  }

  async function claim() {
    if (!giftId || busy || !client) return;
    setBusy(true);
    setError(null);
    const { data, error: rpcError } = await client.rpc("bot_gift_claim", { p_gift: giftId });
    setBusy(false);
    if (rpcError) {
      setError(rpcError.message);
      return;
    }
    const result = (data ?? {}) as { result?: string };
    if (result.result === "won") setClaimResult("won");
    else if (result.result === "lost") setClaimResult("lost");
    void loadGift();
  }

  const title = str(meta.title);

  // ---------- Duyuru / DM ----------
  if (kind === "dm") {
    const image = str(meta.image);
    return (
      <div className="w-full min-w-[220px]">
        <div className="rounded-xl border border-[#8b5cf6]/35 bg-gradient-to-br from-[#1c1430] to-[#241a3d] p-3">
          <p className="text-[0.6rem] font-bold uppercase tracking-wider text-[#c4b5fd]">
            🤖 Lumi Bot
          </p>
          {title ? <p className="mt-1 text-[0.92rem] font-extrabold leading-snug">{title}</p> : null}
          {image ? (
            /* eslint-disable-next-line @next/next/no-img-element */
            <img
              src={image}
              alt=""
              className="mt-2 max-h-60 w-full rounded-lg object-cover"
              loading="lazy"
            />
          ) : null}
          {str(meta.html) ? (
            <RichContent html={str(meta.html)} className="mt-1.5 text-[0.8rem] leading-relaxed text-muted" />
          ) : message.body && message.body !== "Duyuru" ? (
            <p className="mt-1.5 whitespace-pre-line text-[0.8rem] leading-relaxed text-muted">
              {message.body}
            </p>
          ) : null}

          <BotLinkButton value={meta.button} />
        </div>
      </div>
    );
  }

  // ---------- Anket ----------
  if (kind === "survey") {
    const options = survey?.options ?? strArray(meta.options);
    const images = strArray(meta.images);
    const counts = survey?.counts ?? options.map(() => 0);
    const total = survey?.total ?? 0;
    const voted = survey?.my_vote !== null && survey?.my_vote !== undefined;
    const open = survey?.open ?? true;

    return (
      <div className="w-full min-w-[240px]">
        <div className="rounded-xl border border-[#38bdf8]/30 bg-gradient-to-br from-[#0e1c2b] to-[#122333] p-3">
          <p className="text-[0.6rem] font-bold uppercase tracking-wider text-[#7dd3fc]">
            📊 Anket
          </p>
          <p className="mt-1 text-[0.92rem] font-extrabold leading-snug">{str(meta.title) || "Anket"}</p>
          {str(meta.html) ? (
            <RichContent html={str(meta.html)} className="mt-1 text-[0.76rem] leading-relaxed text-muted" />
          ) : str(meta.body) ? (
            <p className="mt-1 whitespace-pre-line text-[0.76rem] leading-relaxed text-muted">
              {str(meta.body)}
            </p>
          ) : null}

          {images.length > 0 && (
            <div className={`mt-2 grid gap-1.5 ${images.length === 1 ? "" : "grid-cols-2"}`}>
              {images.slice(0, 3).map((src) => (
                /* eslint-disable-next-line @next/next/no-img-element */
                <img
                  key={src}
                  src={src}
                  alt=""
                  className="max-h-44 w-full rounded-lg object-cover"
                  loading="lazy"
                />
              ))}
            </div>
          )}

          <div className="mt-2 space-y-1.5">
            {options.map((option, index) => {
              const count = counts[index] ?? 0;
              const pct = total > 0 ? Math.round((count / total) * 100) : 0;
              const showResults = voted || !open;
              return (
                <button
                  key={`${option}-${index}`}
                  type="button"
                  disabled={!open || voted || busy}
                  onClick={() => void vote(index)}
                  className={`relative w-full overflow-hidden rounded-lg border px-2.5 py-2 text-left text-[0.78rem] transition ${
                    survey?.my_vote === index
                      ? "border-[#38bdf8] bg-[#38bdf8]/15 text-text"
                      : "border-line bg-white/4 text-text hover:border-[#38bdf8]/50 disabled:opacity-70"
                  }`}
                >
                  {showResults && (
                    <span
                      className="absolute inset-y-0 left-0 bg-[#38bdf8]/18"
                      style={{ width: `${pct}%` }}
                      aria-hidden
                    />
                  )}
                  <span className="relative flex items-center justify-between gap-2">
                    <span className="flex items-center gap-3">
                      {!showResults ? (
                        <span className="grid h-3.5 w-3.5 shrink-0 place-items-center rounded-full border border-muted-2" />
                      ) : (
                        <span className="text-[0.7rem] font-bold text-[#7dd3fc]">{pct}%</span>
                      )}
                      <span>{option}</span>
                    </span>
                    {showResults && (
                      <span className="text-[0.65rem] text-muted-2">{count} oy</span>
                    )}
                  </span>
                </button>
              );
            })}
          </div>

          <div className="mt-2 flex items-center justify-between text-[0.62rem] text-muted-2">
            <span>{total} oy</span>
            <span>
              {now === null ? "" : open ? remainingLabel(survey?.ends_at ?? str(meta.ends_at), now) : "Anket kapandı"}
            </span>
          </div>
          {voted && <p className="mt-1 text-[0.62rem] text-[#7dd3fc]">Oyun kaydedildi ✓</p>}
          {error && <p className="mt-1 text-[0.62rem] text-danger">{error}</p>}
        </div>
      </div>
    );
  }

  // ---------- Soru Sor ----------
  if (kind === "question") {
    const endsAt = question?.ends_at ?? str(meta.ends_at);
    const open = now === null ? true : new Date(endsAt).getTime() > now;
    const myAnswer = question?.my_answer ?? null;
    const total = question?.total ?? 0;

    return (
      <div className="w-full min-w-[240px]">
        <div className="overflow-hidden rounded-xl border border-[#a78bfa]/40 bg-gradient-to-br from-[#1e1233] via-[#241640] to-[#191026]">
          <div className="bg-gradient-to-r from-[#8b5cf6] to-[#6366f1] px-3 py-1.5 text-center">
            <p className="text-[0.7rem] font-black uppercase tracking-[0.16em] text-[#120a24]">
              🙋 SORU
            </p>
          </div>
          <div className="p-3">
            <p className="text-[0.9rem] font-extrabold leading-snug text-[#ddd0ff]">
              {question?.title ?? str(meta.title)}
            </p>
            {(question?.body || str(meta.body)) && (
              <RichContent
                html={question?.body ?? str(meta.body)}
                className="mt-1 text-[0.78rem] leading-relaxed text-[#e4dbff]"
              />
            )}

            <p className="mt-2 text-[0.62rem] text-[#c4b5fd]/80">
              {open ? remainingLabel(endsAt, now ?? Date.now()) : "Süre doldu"} · cevap yazıp
              gönderebilirsin
            </p>

            {open ? (
              <>
                <textarea
                  className="field mt-2 min-h-20 w-full resize-y text-[0.78rem]"
                  value={answerDraft}
                  onChange={(event) => {
                    setAnswerDraft(event.target.value);
                    setAnswerSaved(false);
                  }}
                  maxLength={1000}
                  placeholder={myAnswer ? "Cevabını güncelle…" : "Cevabını yaz…"}
                />
                <button
                  type="button"
                  onClick={() => void sendAnswer()}
                  disabled={busy}
                  className="mt-2 w-full rounded-lg bg-gradient-to-r from-[#8b5cf6] to-[#6366f1] py-2.5 text-[0.82rem] font-extrabold text-white transition active:scale-[0.99] disabled:opacity-60"
                >
                  {busy ? "Gönderiliyor…" : myAnswer ? "Cevabı güncelle" : "Cevabı gönder"}
                </button>
                {answerSaved && (
                  <p className="mt-1 text-[0.62rem] text-mint">Cevabın kaydedildi ✓</p>
                )}
              </>
            ) : (
              <div className="mt-2 rounded-lg border border-[#a78bfa]/30 bg-white/5 px-2.5 py-2">
                <p className="text-[0.72rem] font-bold text-[#ddd0ff]">⏳ Süre doldu</p>
                <p className="mt-0.5 text-[0.62rem] text-muted-2">
                  Bu soruya artık cevap yazılamıyor.
                </p>
                {myAnswer && (
                  <p className="mt-1.5 whitespace-pre-line text-[0.7rem] leading-relaxed text-muted">
                    Cevabın: {myAnswer}
                  </p>
                )}
              </div>
            )}

            {total > 0 && (
              <p className="mt-1.5 text-[0.6rem] text-muted-2">{total} cevap geldi</p>
            )}
            {error && <p className="mt-1 text-[0.62rem] text-danger">{error}</p>}
          </div>
        </div>
      </div>
    );
  }

  // ---------- Soru süresi bitti ----------
  if (kind === "question_end") {
    return (
      <div className="w-full min-w-[240px]">
        <div className="rounded-xl border border-[#a78bfa]/30 bg-[#1a1230] p-3">
          <p className="text-[0.6rem] font-bold uppercase tracking-wider text-[#c4b5fd]">
            ⏳ Soru süresi doldu
          </p>
          <p className="mt-1 text-[0.88rem] font-extrabold leading-snug">{str(meta.title)}</p>
          <p className="mt-1 text-[0.68rem] leading-relaxed text-muted">
            Bu soruyu cevaplama süresi doldu. Artık cevap yazılamıyor.
          </p>
          {num(meta.total) > 0 && (
            <p className="mt-1 text-[0.62rem] text-muted-2">Toplam {num(meta.total)} cevap</p>
          )}
        </div>
      </div>
    );
  }

  // ---------- Anket sonucu ----------
  if (kind === "survey_result") {
    const options = strArray(meta.options);
    const counts = Array.isArray(meta.counts) ? (meta.counts as number[]) : options.map(() => 0);
    const total = num(meta.total);
    return (
      <div className="w-full min-w-[240px]">
        <div className="rounded-xl border border-[#38bdf8]/25 bg-[#0e1c2b] p-3">
          <p className="text-[0.6rem] font-bold uppercase tracking-wider text-[#7dd3fc]">
            📊 Anket sonucu
          </p>
          <p className="mt-1 text-[0.88rem] font-extrabold leading-snug">{str(meta.title)}</p>
          <div className="mt-2 space-y-1.5">
            {options.map((option, index) => {
              const count = counts[index] ?? 0;
              const pct = total > 0 ? Math.round((count / total) * 100) : 0;
              return (
                <div key={`${option}-${index}`}>
                  <div className="flex items-center justify-between text-[0.7rem]">
                    <span>{option}</span>
                    <span className="font-semibold text-[#7dd3fc]">
                      {pct}% · {count}
                    </span>
                  </div>
                  <div className="mt-0.5 h-1.5 overflow-hidden rounded-full bg-white/8">
                    <div className="h-full rounded-full bg-[#38bdf8]" style={{ width: `${pct}%` }} />
                  </div>
                </div>
              );
            })}
          </div>
          <p className="mt-2 text-[0.62rem] text-muted-2">Toplam {total} oy</p>
        </div>
      </div>
    );
  }

  // ---------- Drop Gift ----------
  if (kind === "gift") {
    const chips = rewardChips((gift?.reward ?? (meta.reward as Record<string, unknown>)) ?? null);
    const winners = gift?.winners ?? num(meta.winners);
    const remaining = gift?.remaining ?? num(meta.remaining);
    const claimed = gift?.claimed ?? claimResult !== null;
    const state = claimResult ?? (gift?.claimed ? (gift.won ? "won" : "lost") : null);
    const soldOut = remaining <= 0;

    return (
      <div className="w-full min-w-[240px]">
        <div className="overflow-hidden rounded-xl border border-[#f59e0b]/40 bg-gradient-to-br from-[#2b1a06] via-[#33200a] to-[#1d1408]">
          <div className="bg-gradient-to-r from-[#f59e0b] to-[#ef4444] px-3 py-1.5 text-center">
            <p className="text-[0.7rem] font-black uppercase tracking-[0.18em] text-[#1a1206]">
              🎁 DROP GİFT
            </p>
          </div>
          <div className="p-3">
            <p className="text-[0.9rem] font-extrabold leading-snug text-[#fde68a]">
              {gift?.title ?? str(meta.title)}
            </p>
            {str(meta.html) ? (
              <RichContent
                html={str(meta.html)}
                className="mt-1 text-[0.78rem] leading-relaxed text-[#f5e6c8]"
              />
            ) : (
              <p className="mt-1 whitespace-pre-line text-[0.78rem] leading-relaxed text-[#f5e6c8]">
                {gift?.body || message.body}
              </p>
            )}

            {str(meta.image) ? (
              /* eslint-disable-next-line @next/next/no-img-element */
              <img
                src={str(meta.image)}
                alt=""
                className="mt-2 max-h-56 w-full rounded-lg object-cover"
                loading="lazy"
              />
            ) : null}

            {chips.length > 0 && (
              <div className="mt-2 flex flex-wrap gap-1">
                {chips.map((chip) => (
                  <span
                    key={chip}
                    className="rounded-full border border-[#f59e0b]/40 bg-[#f59e0b]/10 px-2 py-0.5 text-[0.6rem] font-semibold text-[#fcd34d]"
                  >
                    {chip}
                  </span>
                ))}
              </div>
            )}

            <p className="mt-2 text-[0.65rem] text-[#f5e6c8]/70">
              {winners > 1 ? `${winners} kişiye verilecek` : "1 kişiye verilecek"} ·{" "}
              {soldOut ? "Tükendi" : `${remaining} ödül kaldı`}
            </p>

            {state === "won" ? (
              <div className="mt-2 rounded-lg border border-mint/40 bg-mint/10 px-2.5 py-2 text-center">
                <p className="text-[0.8rem] font-extrabold text-mint">🎉 Tebrikler, kazandın!</p>
                <p className="mt-0.5 text-[0.62rem] text-muted">
                  Ödülün hesabına otomatik tanımlandı.
                </p>
              </div>
            ) : state === "lost" ? (
              <div className="mt-2 rounded-lg border border-line bg-white/4 px-2.5 py-2 text-center">
                <p className="text-[0.78rem] font-bold text-muted">😔 Maalesef bu sefer yetişemedin</p>
                <p className="mt-0.5 text-[0.62rem] text-muted-2">Bir sonraki hediyede şansını dene.</p>
              </div>
            ) : (
              <button
                type="button"
                onClick={() => void claim()}
                disabled={busy || claimed || soldOut}
                className="mt-2 w-full rounded-lg bg-gradient-to-r from-[#f59e0b] to-[#ef4444] py-2.5 text-[0.82rem] font-extrabold text-[#1a1206] transition active:scale-[0.99] disabled:opacity-60"
              >
                {busy ? "Yakalanıyor…" : soldOut ? "Tükendi" : "🎁 Drop Gifti yakala"}
              </button>
            )}
            {error && <p className="mt-1 text-[0.62rem] text-danger">{error}</p>}
          </div>
        </div>
      </div>
    );
  }

  return <span className="whitespace-pre-line">{message.body}</span>;
}
