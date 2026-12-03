export function getStatusBadgeClass(status: number): string {
  if (status >= 200 && status < 300) {
    return "bg-emerald-500/15 text-emerald-300 border-emerald-500/30";
  }
  if (status >= 300 && status < 400) {
    return "bg-sky-500/15 text-sky-300 border-sky-500/30";
  }
  if (status >= 100 && status < 200) {
    return "bg-cyan-500/15 text-cyan-300 border-cyan-500/30";
  }
  if (status >= 400 && status < 500) {
    return "bg-amber-500/15 text-amber-300 border-amber-500/30";
  }
  return "bg-rose-500/15 text-rose-300 border-rose-500/30";
}

export function formatStatusLabel(status: number): string {
  return status === 0 ? "ERR" : String(status);
}

export function getMethodClass(method: string): string {
  switch (method.toUpperCase()) {
    case "GET":
      return "font-mono text-sky-300 bg-sky-500/15";
    case "POST":
      return "font-mono text-emerald-300 bg-emerald-500/15";
    case "PUT":
    case "PATCH":
      return "font-mono text-amber-300 bg-amber-500/15";
    case "DELETE":
      return "font-mono text-rose-300 bg-rose-500/15";
    case "OPTIONS":
      return "font-mono text-violet-300 bg-violet-500/15";
    default:
      return "font-mono text-slate-300 bg-slate-500/15";
  }
}
