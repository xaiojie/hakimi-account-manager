import React from "react";
import ReactDOM from "react-dom/client";
import App from "./App";
import "./styles.css";

interface ErrorBoundaryState {
  error: Error | null;
}

class ErrorBoundary extends React.Component<
  { children: React.ReactNode },
  ErrorBoundaryState
> {
  state: ErrorBoundaryState = { error: null };

  static getDerivedStateFromError(error: Error): ErrorBoundaryState {
    return { error };
  }

  componentDidCatch(error: Error) {
    console.error("UI Render Error:", error);
  }

  render() {
    if (this.state.error) {
      return (
        <div
          style={{
            width: "100%",
            height: "100%",
            background: "#0d0d0f",
            color: "#fbfbfd",
            display: "flex",
            flexDirection: "column",
            alignItems: "center",
            justifyContent: "center",
            padding: 32,
            gap: 14,
            fontFamily: '"Segoe UI", "Microsoft YaHei UI", sans-serif',
          }}
        >
          <div style={{ fontSize: 17, fontWeight: 700, color: "#f5505b" }}>
            界面渲染发生异常
          </div>
          <pre
            style={{
              maxWidth: 640,
              maxHeight: 220,
              overflow: "auto",
              background: "#161619",
              border: "1px solid rgba(255,255,255,0.14)",
              borderRadius: 10,
              padding: 14,
              fontSize: 12,
              color: "#d7dae2",
              whiteSpace: "pre-wrap",
              userSelect: "text",
            }}
          >
            {this.state.error.message}
            {"\n"}
            {this.state.error.stack ?? ""}
          </pre>
          <button
            onClick={() => window.location.reload()}
            style={{
              padding: "8px 18px",
              borderRadius: 999,
              border: "none",
              background: "linear-gradient(135deg, #ff6f30, #faa825)",
              color: "#111",
              fontWeight: 700,
              cursor: "pointer",
            }}
          >
            重新加载界面
          </button>
        </div>
      );
    }
    return this.props.children;
  }
}

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    <ErrorBoundary>
      <App />
    </ErrorBoundary>
  </React.StrictMode>
);
