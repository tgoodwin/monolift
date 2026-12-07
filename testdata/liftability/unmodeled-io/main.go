package main

import "fmt"

type Point struct {
	X int
	Y int
}

func LogAndShift(point Point) Point {
	fmt.Println("shifting the point...")
	return Point{X: point.X + 1, Y: point.Y}
}

func ProbeLogAndShift() Point {
	return LogAndShift(Point{X: 2, Y: 7})
}

func main() {
	fmt.Println(ProbeLogAndShift())
}
