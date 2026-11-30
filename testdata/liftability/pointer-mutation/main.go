package main

import "fmt"

func Mutate(value *int) {
	*value++
}

func ProbeMutate() int {
	value := 0
	Mutate(&value)
	return value
}

func main() {
	fmt.Println(ProbeMutate())
}
