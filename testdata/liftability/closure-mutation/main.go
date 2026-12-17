package main

import "fmt"

func RunClosure(step func() int) int {
	return step()
}

func ProbeClosure() int {
	count := 0
	inc := func() int {
		count++
		return count
	}
	_ = RunClosure(inc)
	return count
}

func main() {
	fmt.Println(ProbeClosure())
}
