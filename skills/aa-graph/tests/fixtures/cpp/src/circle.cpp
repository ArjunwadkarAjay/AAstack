#include "circle.hpp"
#include <cmath>
namespace geo {
constexpr double PI = 3.14159;

Circle::Circle(double r) : r_(r) {}

/// Area of the circle.
double Circle::area() const { return PI * square(r_); }

double Circle::perimeter() const { return 2 * PI * r_; }

double square(double x) { return x * x; }
}
