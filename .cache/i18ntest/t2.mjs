import { JSDOM, VirtualConsole } from "jsdom";
import fs from "fs";
const vc = new VirtualConsole();
const errs = [];
vc.on("jsdomError", (e) => errs.push("ERR " + e.message));
vc.on("error", (...a) => errs.push("console " + a.join(" ")));
const html = fs.readFileSync("/home/user/Cpmsatis/docs/index.html", "utf8");
const dom = new JSDOM(html, {
  runScripts: "dangerously",
  url: "https://srcshop1.github.io/Cpmsatis/",
  pretendToBeVisual: true,
  virtualConsole: vc,
  beforeParse(win) {
    win.localStorage.setItem("cpmsatis.lang", "en");
    win.fetch = () => Promise.reject(new Error("offline"));
    win.matchMedia = () => ({ matches: false, addEventListener() {}, removeEventListener() {} });
  },
});
await new Promise((r) => setTimeout(r, 4000));
const doc = dom.window.document;
console.log("html lang:", doc.documentElement.lang);
const txt = (doc.body.textContent || "").replace(/\s+/g, " ").slice(0, 400);
console.log("BODY:", txt);
console.log("ERRORS:", errs.slice(0, 3));
