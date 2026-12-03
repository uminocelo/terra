import "./styles/site.css";
import { mountChrome } from "./shared/chrome";

const current = document.body.dataset.learnCurrent ?? "index";
mountChrome({ active: "learn", learnCurrent: current });
