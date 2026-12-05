import { JSDOM } from "jsdom";
import fs from "fs";
const html = fs.readFileSync("/home/user/Cpmsatis/docs/index.html", "utf8");
const dom = new JSDOM(html, {
  runScripts: "dangerously",
  url: "https://srcshop1.github.io/Cpmsatis/",
  resources: undefined,
  pretendToBeVisual: true,
  beforeParse(win) {
    win.localStorage.setItem("cpmsatis.lang", "en");
    win.fetch = () => Promise.reject(new Error("offline"));
  },
});
await new Promise((r) => setTimeout(r, 2500));
const body = dom.window.document.body.textContent || "";
const checks = ["Listings", "Sign in", "Notifications", "Profile"];
console.log(checks.map((c) => `${c}: ${body.includes(c)}`).join(" | "));
console.log("Türkçe kalan örnek:", /İlanlar|Giriş Yap|Bildirimler/.test(body));
