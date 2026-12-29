// Imita a VPN até o Colab: 250 ms de atraso, 40 KB/s por conexão e uma queda a cada 7 pedidos.
import http from 'node:http'; import fs from 'node:fs';
const dado = Buffer.alloc(4_300_123); for (let i = 0; i < dado.length; i++) dado[i] = (i * 31 + (i >> 9)) & 255; fs.writeFileSync('/tmp/original.bin', dado); let n = 0;
http.createServer((q, r) => {
  const [a, b] = q.headers.range.match(/\d+/g).map(Number), f = Math.min(b, dado.length - 1), queda = ++n % 7 === 0;
  setTimeout(() => {
    r.writeHead(206, { 'Content-Range': `bytes ${a}-${f}/${dado.length}`, 'Content-Length': f - a + 1 }); let i = a;
    const t = setInterval(() => { if (queda && i > a + 60000) { clearInterval(t); return r.destroy(); } const e = Math.min(i + 4000, f + 1); r.write(dado.subarray(i, e)); i = e; if (i > f) { clearInterval(t); r.end(); } }, 100);
  }, 250);
}).listen(4777);
