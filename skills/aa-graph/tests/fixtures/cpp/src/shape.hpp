#pragma once
#include <string>
namespace geo {
/// Base shape.
class Shape {
public:
  virtual double area() const = 0;
  std::string name;
};
double square(double x);
}
