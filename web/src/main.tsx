import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { WagmiProvider } from "wagmi";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { loadRuntime } from "./config";
import { makeWagmiConfig } from "./wallet/wagmi";
import { App } from "./App";
import "./styles.css";

const root = createRoot(document.getElementById("root")!);
const queryClient = new QueryClient();

loadRuntime()
  .then((rt) => {
    const config = makeWagmiConfig(rt);
    root.render(
      <StrictMode>
        <WagmiProvider config={config}>
          <QueryClientProvider client={queryClient}>
            <App rt={rt} />
          </QueryClientProvider>
        </WagmiProvider>
      </StrictMode>,
    );
  })
  .catch((e: Error) => {
    root.render(<main className="fatal"><h1>IMD Christmas Tree</h1><p role="alert">The deployment configuration did not load: {e.message}</p></main>);
  });
