#pragma once
#include "shape.hpp"
namespace geo {
/** A circle. */
class Circle : public Shape {
public:
  explicit Circle(double r);
  double area() const override;
  double perimeter() const;
private:
  double r_;
};
}
