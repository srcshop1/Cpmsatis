"use client";

import { useEffect, useRef } from "react";
import { sanitizeHtml } from "@/lib/sanitize";

type RichEditorProps = {
  value: string;
  onChange: (html: string) => void;
  placeholder?: string;
  minHeightClass?: string;
};

const SIZES = [
  { value: "2", label: "Küçük" },
  { value: "3", label: "Normal" },
  { value: "5", label: "Büyük" },
  { value: "6", label: "Çok büyük" },
];

const FONTS = [
  { value: "", label: "Yazı tipi" },
  { value: "DejaVu Sans, Arial, sans-serif", label: "Sade" },
  { value: "Georgia, 'Times New Roman', serif", label: "Serif" },
  { value: "'Courier New', monospace", label: "Mono" },
  { value: "Verdana, Geneva, sans-serif", label: "Verdana" },
];

const COLORS = ["#eef2f8", "#ff8a1f", "#35d49a", "#6c8cff", "#ff5c6c"];

/** İlan açıklamasındaki araç çubuğunun aynısı — bot mesajları için. */
export function RichEditor({
  value,
  onChange,
  placeholder,
  minHeightClass = "min-h-28",
}: RichEditorProps) {
  const ref = useRef<HTMLDivElement>(null);
  const lastValue = useRef<string>("");

  useEffect(() => {
    const element = ref.current;
    if (!element) return;
    if (value !== lastValue.current && element.innerHTML !== value) {
      element.innerHTML = value;
      lastValue.current = value;
    }
  }, [value]);

  function emit() {
    const html = ref.current?.innerHTML ?? "";
    lastValue.current = html;
    onChange(html);
  }

  function exec(command: string, arg?: string) {
    ref.current?.focus();
    document.execCommand(command, false, arg);
    emit();
  }

  return (
    <div>
      <div className="flex flex-wrap items-center gap-1 rounded-t-xl border border-line bg-surface-2/60 p-1.5">
        <ToolButton label="B" title="Kalın" className="font-bold" onClick={() => exec("bold")} />
        <ToolButton label="I" title="İtalik" className="italic" onClick={() => exec("italic")} />
        <ToolButton
          label="U"
          title="Altı çizili"
          className="underline"
          onClick={() => exec("underline")}
        />
        <span className="mx-1 h-5 w-px bg-line" />
        <select
          className="h-7 rounded-md border border-line bg-ink px-1.5 text-[0.7rem] text-muted outline-none"
          onChange={(event) => exec("fontSize", event.target.value)}
          value="3"
          aria-label="Yazı boyutu"
        >
          {SIZES.map((size) => (
            <option key={size.value} value={size.value}>
              {size.label}
            </option>
          ))}
        </select>
        <select
          className="h-7 rounded-md border border-line bg-ink px-1.5 text-[0.7rem] text-muted outline-none"
          onChange={(event) => exec("fontName", event.target.value)}
          value=""
          aria-label="Yazı tipi"
        >
          {FONTS.map((font) => (
            <option key={font.label} value={font.value}>
              {font.label}
            </option>
          ))}
        </select>
        <span className="mx-1 h-5 w-px bg-line" />
        {COLORS.map((color) => (
          <button
            key={color}
            type="button"
            title={`Renk ${color}`}
            onClick={() => exec("foreColor", color)}
            className="h-5 w-5 rounded-full border border-white/20"
            style={{ backgroundColor: color }}
            aria-label={`Metin rengi ${color}`}
          />
        ))}
        <span className="mx-1 h-5 w-px bg-line" />
        <ToolButton label="•" title="Madde işareti" onClick={() => exec("insertUnorderedList")} />
      </div>

      <div
        ref={ref}
        contentEditable
        suppressContentEditableWarning
        spellCheck={false}
        onContextMenu={(event) => event.preventDefault()}
        onInput={emit}
        onBlur={emit}
        data-placeholder={placeholder}
        className={`rich-editor ${minHeightClass} w-full rounded-b-xl border border-t-0 border-line bg-ink/70 p-3 text-[0.85rem] leading-relaxed outline-none focus:border-accent/60 [&:empty]:before:text-muted-2 [&:empty]:before:content-[attr(data-placeholder)]`}
      />
    </div>
  );
}

function ToolButton({
  label,
  title,
  className = "",
  onClick,
}: {
  label: string;
  title: string;
  className?: string;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      title={title}
      onMouseDown={(event) => event.preventDefault()}
      onClick={onClick}
      className={`grid h-7 min-w-7 place-items-center rounded-md border border-line bg-ink px-1.5 text-[0.75rem] text-muted transition hover:text-text ${className}`}
    >
      {label}
    </button>
  );
}

/** Zengin metni (HTML) güvenli şekilde gösterir. */
export function RichContent({ html, className = "" }: { html: string; className?: string }) {
  return (
    <div
      className={`bot-rich ${className}`}
      dangerouslySetInnerHTML={{ __html: sanitizeHtml(html) }}
    />
  );
}

/** HTML'i düz metne indirger (önizleme / sayım için). */
export function htmlToPlain(html: string): string {
  return html
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<\/(p|div|li)>/gi, "\n")
    .replace(/<[^>]*>/g, "")
    .replace(/&nbsp;/gi, " ")
    .replace(/&amp;/gi, "&")
    .replace(/&lt;/gi, "<")
    .replace(/&gt;/gi, ">")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}
