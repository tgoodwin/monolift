package main

import "fmt"

func BumpSlice(sub []int) {
	sub[0] = 99
}

func SumSlice(sub []int) int {
	total := 0
	for i := 0; i < len(sub); i++ {
		total += sub[i]
	}
	return total
}

func ProbeSliceMutation() int {
	xs := []int{1, 2, 3, 4}
	BumpSlice(xs[1:3])
	return xs[1]
}

func ProbeSliceRead() int {
	xs := []int{1, 2, 3, 4}
	return SumSlice(xs[1:3])
}

func main() {
	fmt.Printf("mut=%d sum=%d\n", ProbeSliceMutation(), ProbeSliceRead())
}
