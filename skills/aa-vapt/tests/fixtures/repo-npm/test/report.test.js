import { render } from '../src/report.js';
import assert from 'node:assert';
assert.ok(render({ title: 'x' }).includes('x'));
