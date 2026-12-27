#ifndef DSTORM_BOOST_BACK_INSERTER_H
#define DSTORM_BOOST_BACK_INSERTER_H

#include <iterator>
#include <cstddef>

namespace boost {

/** Output iterator that appends a default-constructed element and yields a
 *  reference to it on dereference. Written without iterator_facade so that
 *  std::iterator_traits (and thus boost::iterator_category) see all five
 *  nested typedefs with current Boost and libc++. */
template <typename Container>
class back_insert_iterator 
{
    Container* c;
    typedef typename Container::value_type Value;

  public:
    /* Not output_iterator_tag: any_iterator then expects the iterator itself to be
     * the assignment target. We yield a reference like a readable iterator, so
     * declare a std category (libc++ needs one) whose traversal is at least
     * incrementable. */
    typedef std::input_iterator_tag iterator_category;
    typedef Value value_type;
    typedef std::ptrdiff_t difference_type;
    typedef Value* pointer;
    typedef Value& reference;

    back_insert_iterator( Container& c ) : c(&c) {}
    Value& operator*() const { c->push_back( Value() ); return c->back(); }
    back_insert_iterator& operator++() { return *this; }
    back_insert_iterator operator++(int) { return *this; }
};

template <typename Container>
back_insert_iterator<Container> back_inserter( Container& c )
    { return back_insert_iterator<Container>(c); }

}

#endif
