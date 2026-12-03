import "./styles/site.css";
import { mountChrome } from "./shared/chrome";

mountChrome({ active: "home" });

const canvasHost = document.querySelector<HTMLElement>("[data-hero-canvas]");
if (canvasHost) {
  void import("./three/hero").then(({ mountHero }) => {
    mountHero(canvasHost);
  });
}
