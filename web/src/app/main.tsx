import "@/index.css";
import { createRoot } from "react-dom/client";
import { App } from "./App";
import { Providers } from "./providers";

const root = document.getElementById("root");
if (!root) throw new Error("Missing root element");
createRoot(root).render(
  <Providers>
    <App />
  </Providers>,
);
