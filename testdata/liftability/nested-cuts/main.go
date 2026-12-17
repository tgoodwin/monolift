package main

import "fmt"

type Point struct {
	X int
	Y int
}

func Shift(point Point) Point {
	return Point{X: point.X + 1, Y: point.Y}
}

func ApplyShift(point Point) Point {
	return Shift(point)
}

func Run(point Point) (Point, error) {
	return ApplyShift(point), nil
}

func ProbeRun() Point {
	result, err := Run(Point{X: 2, Y: 7})
	if err != nil {
		panic(err)
	}
	return result
}

func ProbeRunHandleError() Point {
	result, err := Run(Point{X: 2, Y: 7})
	if err != nil {
		return Point{X: -1, Y: -1}
	}
	return result
}

func main() {
	input := Point{X: 2, Y: 7}
	result, err := Run(input)
	if err != nil {
		panic(err)
	}
	fmt.Printf("input=%v output=%v\n", input, result)
}
