#include "alloc.h"

#include <vector>

int main()
{
	Firebird::MemoryPool::initDefaultPool();

	bool result = false;
	{
		std::vector<int, Firebird::PoolAllocator<int>> vector
		{
			Firebird::PoolAllocator<int>(*getDefaultMemoryPool())
		};

		vector.push_back(1);
		auto copied = vector;
		result = copied.size() == 1 && copied[0] == 1 &&
			copied.get_allocator() == vector.get_allocator();
	}

	return result ? 0 : 1;
}
