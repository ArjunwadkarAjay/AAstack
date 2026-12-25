// Uses the vulnerable APIs so reachability analysis has something to find.
const _ = require('lodash');
const parseArgs = require('minimist');

const args = parseArgs(process.argv.slice(2));
const config = _.zipObjectDeep(['a.b'], [args.value]);
const render = _.template('Hello <%= name %>');
console.log(render({ name: config.a.b }));
