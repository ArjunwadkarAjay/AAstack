module Main where

import Shop.Cart

main :: IO ()
main = print (checkout (add (Line "apple" 100) empty))
