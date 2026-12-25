local util = require("app.util")
local json = require "cjson"

local Cart = {}
Cart.__index = Cart

DEFAULT_QTY = 1

--- Create an empty cart.
function Cart.new()
  return setmetatable({ items = {} }, Cart)
end

function Cart:add(sku, qty)
  self.items[util.trim(sku)] = qty or DEFAULT_QTY
  return self:size()
end

function Cart:size()
  local n = 0
  for _ in pairs(self.items) do n = n + 1 end
  return n
end

local function encode(cart)
  return json.encode(cart.items)
end

function Cart:dump()
  return encode(self)
end

return Cart
