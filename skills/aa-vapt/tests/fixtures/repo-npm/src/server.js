import express from 'express';
import { render } from './report.js';

export function start(port) {
  const app = express();
  app.get('/', (req, res) => res.send(render(req.query)));
  return app.listen(port);
}
