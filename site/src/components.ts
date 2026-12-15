import "./styles/site.css";
import "./styles/components.css";
import { mountChrome } from "./shared/chrome";
import widgets from "./components.json";

mountChrome({ active: "components" });

const groups = document.querySelector("#groups")!;
const search = document.querySelector<HTMLInputElement>(".gallery input")!;
const results = document.querySelector("#results")!;
const grid = document.querySelector("#widgets")!;
const template = document.querySelector<HTMLTemplateElement>("#widget")!;
let category = "All";

const cards = widgets.map(({ group, code, preview }) => {
  const card = template.content
    .querySelector("article")!
    .cloneNode(true) as HTMLElement;
  const name = code.split("(")[0].split(".").pop()!;
  const title = name.replaceAll("_", " ").replace(/^./, (c) => c.toUpperCase());
  card.querySelector("h2")!.textContent = title;
  const link = card.querySelector("a")!;
  link.href = `https://hexdocs.pm/terra/Terra.Widget.html#${name}/2`;
  link.textContent = `${name}/2 ↗`;
  const snapshot = card.querySelector<HTMLElement>(".snapshot")!;
  snapshot.textContent = preview;
  const example = card.querySelector<HTMLElement>(".example")!;
  example.querySelector("code")!.textContent = code;
  const [toggle, copy] = card.querySelectorAll("button");
  function showCode(show: boolean) {
    snapshot.hidden = show;
    example.hidden = !show;
    toggle.setAttribute("aria-pressed", String(show));
    toggle.textContent = show ? "Preview" : "Code";
  }
  toggle.onclick = () => showCode(example.hidden);
  let reset: number;
  copy.onclick = async () => {
    try {
      await navigator.clipboard.writeText(code);
      copy.textContent = "Copied!";
    } catch {
      showCode(true);
      window.getSelection()?.selectAllChildren(example);
      copy.textContent = "Copy manually";
    }
    clearTimeout(reset);
    reset = window.setTimeout(() => (copy.textContent = "Copy code"), 2400);
  };
  grid.append(card);
  return {
    card,
    group,
    terms: [
      title,
      name,
      group,
      name === "badge" ? "tag pill" : "",
      name === "timer" ? "stopwatch" : "",
      name === "status_bar" ? "footer" : "",
    ]
      .join(" ")
      .toLowerCase(),
  };
});

function filter() {
  const query = search.value.trim().toLowerCase();
  let count = 0;
  for (const { card, group, terms } of cards) {
    card.hidden =
      (category !== "All" && category !== group) || !terms.includes(query);
    if (!card.hidden) count++;
  }
  results.textContent = count
    ? `${count} component${count === 1 ? "" : "s"}`
    : "No matches. Try another name or category.";
  for (const button of groups.querySelectorAll("button")) {
    button.setAttribute(
      "aria-pressed",
      String(button.textContent === category),
    );
  }
}

for (const group of new Set([
  "All",
  ...widgets.map((widget) => widget.group),
])) {
  const button = document.createElement("button");
  button.textContent = group;
  button.onclick = () => {
    category = group;
    filter();
  };
  groups.append(button);
}
search.oninput = filter;
filter();
