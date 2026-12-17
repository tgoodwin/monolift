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

// MutateErr has an error channel, so only the pointer effect can justify refusal.
func MutateErr(value *int) error {
	*value++
	return nil
}

func ProbeMutateErr() int {
	value := 0
	if err := MutateErr(&value); err != nil {
		return -1
	}
	return value
}

func main() {
	fmt.Println(ProbeMutate())
}
