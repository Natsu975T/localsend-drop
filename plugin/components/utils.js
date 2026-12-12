.pragma library

function formatBytes(n) {
    if (n === undefined || n === null || isNaN(n))
        return "";
    const units = ["B", "KB", "MB", "GB", "TB"];
    let i = 0;
    let v = n;
    while (v >= 1024 && i < units.length - 1) {
        v /= 1024;
        i++;
    }
    return (i === 0 ? v.toFixed(0) : v.toFixed(v < 10 ? 1 : 0)) + " " + units[i];
}

function urlToPath(url) {
    const s = url.toString();
    if (!s.startsWith("file://"))
        return "";
    let p = s.substring(7);
    if (!p.startsWith("/"))  // file://host/path
        p = p.substring(p.indexOf("/"));
    try {
        return decodeURIComponent(p);
    } catch (e) {
        return p;
    }
}

function deviceIcon(dev) {
    switch (dev ? dev.deviceType : "") {
    case "mobile":
        return "smartphone";
    case "web":
        return "language";
    case "headless":
        return "terminal";
    case "server":
        return "dns";
    default:
        return "computer";
    }
}

const running = ["preparing", "waiting", "sending", "cancelling"];

function isRunning(t) {
    return !!t && running.indexOf(t.state) >= 0;
}
