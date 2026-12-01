const fs = require('fs');
const src = fs.readFileSync(process.argv[2], 'utf8');
const Elm = new Function(src + '\nreturn this.Elm;').call(global);
const app = Elm.Main.init({ flags: null });
app.ports.out.subscribe((s) => { process.stdout.write(s + "\n"); });
