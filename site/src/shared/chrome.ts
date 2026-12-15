export type NavLink = { href: string; label: string; external?: boolean };

const LEARN_CHAPTERS = [
  { href: "install.html", label: "Install" },
  { href: "first-app.html", label: "First app" },
  { href: "the-loop.html", label: "The loop" },
  { href: "building-tuis.html", label: "Building TUIs" },
  { href: "chat-shaped.html", label: "Chat-shaped apps" },
  { href: "testing.html", label: "Testing" },
] as const;

function withBase(path: string): string {
  const base = import.meta.env.BASE_URL;
  if (path.startsWith("http")) return path;
  return `${base}${path.replace(/^\//, "")}`;
}

export function mountChrome(options: {
  active?: "home" | "learn" | string;
  learnCurrent?: string;
}): void {
  const header = document.querySelector<HTMLElement>("[data-chrome-header]");
  const footer = document.querySelector<HTMLElement>("[data-chrome-footer]");
  const learnNav = document.querySelector<HTMLElement>("[data-learn-nav]");

  if (header) {
    header.innerHTML = `
      <div class="site-header__inner">
        <a class="brand" href="${withBase("")}">
          <img class="brand__mark" src="${withBase("terra.svg")}" width="32" height="32" alt="" />terra
        </a>
        <nav class="nav" aria-label="Primary">
          <a href="${withBase("learn/")}" ${options.active === "learn" || options.learnCurrent ? 'aria-current="page"' : ""}>Learn</a>
          <a href="${withBase("components/")}" ${options.active === "components" ? 'aria-current="page"' : ""}>Components</a>
          <a href="${withBase("compare/")}" ${options.active === "compare" ? 'aria-current="page"' : ""}>Compare</a>
          <a href="https://hexdocs.pm/terra" rel="noopener">HexDocs</a>
          <a href="https://github.com/uminocelo/terra" rel="noopener">GitHub</a>
          <a class="nav__cta" href="https://hex.pm/packages/terra" rel="noopener">Hex</a>
        </nav>
      </div>
    `;
  }

  if (footer) {
    footer.innerHTML = `
      <div class="site-footer__inner">
        <p>Terra — zero-dependency Elm-style TUI for Elixir. OTP 28+.</p>
        <nav aria-label="Footer">
          <a href="https://hex.pm/packages/terra" rel="noopener">Hex</a>
          <a href="https://hexdocs.pm/terra" rel="noopener">HexDocs</a>
          <a href="https://github.com/uminocelo/terra" rel="noopener">GitHub</a>
          <a href="https://github.com/uminocelo/terra/blob/main/LICENSE" rel="noopener">MIT</a>
        </nav>
      </div>
    `;
  }

  if (learnNav) {
    const items = LEARN_CHAPTERS.map((chapter, index) => {
      const current = options.learnCurrent === chapter.href;
      return `<li><a href="${withBase(`learn/${chapter.href}`)}" ${current ? 'aria-current="page"' : ""}>${index + 1}. ${chapter.label}</a></li>`;
    }).join("");

    learnNav.innerHTML = `
      <h2>Learn</h2>
      <ol>
        <li><a href="${withBase("learn/")}" ${options.learnCurrent === "index" ? 'aria-current="page"' : ""}>Overview</a></li>
        ${items}
      </ol>
    `;
  }

  document.querySelectorAll<HTMLButtonElement>("[data-copy]").forEach((button) => {
    button.addEventListener("click", async () => {
      const id = button.getAttribute("data-copy");
      const block = id ? document.getElementById(id) : null;
      const text = block?.textContent ?? "";
      try {
        await navigator.clipboard.writeText(text);
        const prev = button.textContent;
        button.textContent = "Copied";
        window.setTimeout(() => {
          button.textContent = prev;
        }, 1200);
      } catch {
        button.textContent = "Failed";
      }
    });
  });
}

export { LEARN_CHAPTERS, withBase };
