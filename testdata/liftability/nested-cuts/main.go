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

func main() {
	input := Point{X: 2, Y: 7}
	result, err := Run(input)
	if err != nil {
		panic(err)
	}
	fmt.Printf("input=%v output=%v\n", input, result)
}
