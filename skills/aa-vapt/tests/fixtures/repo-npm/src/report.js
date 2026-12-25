import _ from 'lodash';

export function render(data) {
  const view = _.merge({ title: 'Report' }, data);
  return _.template('<h1><%= title %></h1>')(view);
}
