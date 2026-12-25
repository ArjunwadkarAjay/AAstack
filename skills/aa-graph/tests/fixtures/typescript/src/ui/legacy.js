const { quote } = require('../lib/pricing');
class Legacy { run(c) { return quote(c); } }
function helper() { return new Legacy().run(null); }
module.exports = { helper };
