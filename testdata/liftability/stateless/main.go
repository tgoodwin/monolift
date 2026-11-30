package main

import "fmt"

type Point struct {
	X int
	Y int
}

func Shift(point Point) (Point, error) {
	return Point{X: point.X + 1, Y: point.Y}, nil
}

func main() {
	input := Point{X: 2, Y: 7}
	result, err := Shift(input)
	if err != nil {
		panic(err)
	}
	fmt.Printf("input=%v output=%v\n", input, result)
}
