#include <iostream>
#include "circle.hpp"

int main() {
  geo::Circle c{2.0};
  auto *p = new geo::Circle(1.0);
  std::cout << c.area() << p->perimeter() << std::endl;
  delete p;
  return 0;
}
