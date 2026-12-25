local Cart = require("app.cart")

local function run()
  local c = Cart.new()
  c:add(" apple ", 2)
  print(c:dump())
end

run()
